import com.assemblogue.plr.io.Storage
import com.assemblogue.plr.lib.EntityNode
import com.assemblogue.plr.lib.FileNode
import com.assemblogue.plr.lib.PLR
import com.assemblogue.plr.lib.model.PublicRoot
import com.assemblogue.plr.lib.searchNodeFiles
import com.assemblogue.plr.util.CLASS_OSS
import com.assemblogue.plr.util.PROP_OSS
import com.assemblogue.plr.util.PROP_OSS_CONTAINERS
import com.assemblogue.plr.util.PROP_OSS_ID
import com.fasterxml.jackson.databind.JsonNode
import com.fasterxml.jackson.databind.ObjectMapper
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.apache.poi.ss.usermodel.WorkbookFactory
import java.io.File
import java.io.InputStream
import java.security.MessageDigest
import java.text.MessageFormat
import java.time.Instant
import java.util.ResourceBundle
import java.util.Properties
import java.util.zip.ZipFile
import java.util.zip.ZipInputStream
import java.util.zip.ZipEntry
import java.util.concurrent.TimeUnit

data class FileToUpload(
	val linkName: String,
	val id: String,
	val labels: Map<String, String>,
	val format: String = "application/ld+json",
	val content: String = ""
)

data class FileInStorage(
	val linkName: String,
	val labels: Map<String, String>,
	val format: String,
	val node: FileNode
)

class ClientException(s: String) : RuntimeException(s) {}

class Hasher {
	private val md = MessageDigest.getInstance("SHA-256")
	fun sha256(str: String): String {
		val digest = md.digest(str.toByteArray())
		return digest.fold("", { s, it -> s + "%02x".format(it) })
	}
}

class Res {
	private val formatter = MessageFormat("")
	fun format(messageId: String, vararg args: Any): String {
		formatter.applyPattern(
			ResourceBundle.getBundle("messages", XMLResourceBundleControl())
				.getString(messageId)
		)
		return formatter.format(args)
	}
}

class Client {
	companion object {
		val res = Res()

		fun unzipFile(file: File): Map<String, String> {
			return ZipFile(file).use { zip ->
				zip.entries().asSequence().associate { entry ->
					Pair(entry.name, zip.getInputStream(entry).use { input ->
						input.bufferedReader().use { it.readText() }
					})
				}
			}
		}

		private fun unzipEntries(zis: ZipInputStream): Sequence<ZipEntry> {
			return sequence {
				var entry = zis.getNextEntry()
				while (entry != null) {
					yield(entry)
					zis.closeEntry()
					entry = zis.getNextEntry()
				}
				zis.closeEntry()
			}
		}

		fun unzipInputStream(inputStream: InputStream): Map<String, String> {
			return ZipInputStream(inputStream).use { zis ->
				unzipEntries(zis).associate {
					val bytes = zis.readBytes()
					Pair(it.name!!, bytes.toString(Charsets.UTF_8))
				}
			}
		}

		fun parseLabels(node: JsonNode): Map<String, String> {
			return node.fields().asSequence().associate{ Pair(it.key, it.value.asText())}
		}

		fun parseFileToUpload(linkName: String, node: JsonNode, fileEntries: Map<String, String>): FileToUpload {
			val format: String = node.get("format")?.asText() ?: error("'format' is missing in index")
			val file: String = node.get("file")?.asText() ?: error("'file' is missing in index")
			val id: String = node.get("id")?.asText() ?: error("'id' is missing in index")
			val labels = parseLabels(node.get("label") ?: error("'label' is missing in index"))
			return FileToUpload(
				linkName, id, labels, format,
				fileEntries[file] ?: error("referencing non-existing file"))
		}

		fun filesToUpload(node: JsonNode, fileEntries: Map<String, String>): List<FileToUpload> {
			return PROP_OSS_CONTAINERS.flatMap { linkName ->
				if (node.has(linkName)) {
					node.get(linkName).let { n -> (0 until n.size()).map {
					parseFileToUpload(linkName, n.get(it), fileEntries)
				} } } else {
					listOf()
				}
			}
		}

		fun getPropOssOrCreate(root: PublicRoot): EntityNode {
			val c = root.getProperty(PROP_OSS).filter { it.isEntity() && it.asEntity().isInner() }.map { it.asEntity() }
			when (c.size) {
				0 -> {
					val ossNode = root.node.newInnerEntity(PROP_OSS, CLASS_OSS)
					root.node.syncAndWait()
					return ossNode
				}
				1 -> {
					return c[0]
				}
				else -> {
					System.err.println("more than one oss node: $c")
					return c[0]
				}
			}
		}

		fun filesInStorage(node: EntityNode): Flow<FileInStorage> = flow {
			PROP_OSS_CONTAINERS.flatMap { linkName ->
				node.getProperty(linkName).map{it.asFile()}.map { fn ->
					val labels = fn.titleValueMap.map{ (k, v) -> (k!! to v!! as String)}.toMap()
					emit(FileInStorage(linkName, labels, fn.format, fn))
				}
			}
		}

		fun getPassphraseEntered(): String {
			println(res.format("enter_passphrase"))
			return readLine()!!
		}

		fun authenticateAndGetStorage(plr: PLR, plrId: String, passphrase: String?, forceAuthentication: Boolean): Storage? {
			val (storageType, userId) = try {
				plrId.split(":", limit = 2).let{ a -> Pair(a[0], a[1])}
			} catch (e: IndexOutOfBoundsException) {
				error(res.format("invalid_user_id", plrId))
			}
			val storages = plr.listStorages().filter {
				x -> x.typeName == storageType && x.userId == userId
			}
			return try {
				if (!forceAuthentication && storages.isNotEmpty()) {
					plr.connectStorage(storages[0])
				} else {
					plr.newStorage(Storage.Type.byName(storageType))
				}
			} catch (e: PLR.StorageNeedPassphraseException) {
				val p = passphrase ?: getPassphraseEntered()
				e.postPassphrase(p.toByteArray())
			}
		}

		fun generateOssId(linkName: String, labels: Map<String, String>, baseName: String, userId: String): String {
			val key = arrayOf(
				"\"$linkName\"",
				labels.filter{(k,_) -> k == "ja" || k == ""}.map{ (k, v) -> "[\"$k\", \"$v\"]"}
			).joinToString(", ", "[", "]")
			return "$userId#" + Hasher().sha256(key).substring(0..15) + "#${baseName}_$linkName"
		}

		fun generateOssId(file: FileInStorage): String {
			return file.node.peerEntity.getProperty(PROP_OSS_ID)[0].asLiteral().value.toString()
		}
		fun generateOssId(file: FileToUpload, userId: String): String {
			return generateOssId(file.linkName, file.labels, file.id, userId)
		}

		fun normalizeOssId(s: String): String {
			val m = Regex("(.*?)#(.*?)#(.*)").matchEntire(s)
			return if (m != null) {
				listOf(m.groups[1], m.groups[2]).map{it!!.value}.joinToString("#")
			} else {
				s
			}
		}

		fun convertUsingOnlineService(content: ByteArray, name: String, endpoint: HttpUrl): Map<String, String> =
			convertUsingOnlineService(listOf(name to content), endpoint)

		fun convertUsingOnlineService(files: List<Pair<String, ByteArray>>, endpoint: HttpUrl): Map<String, String> {
			val client = OkHttpClient.Builder()
				.connectTimeout(60000L, TimeUnit.MILLISECONDS)
				.callTimeout(60000L, TimeUnit.MILLISECONDS)
				.readTimeout(60000L, TimeUnit.MILLISECONDS)
				.build()
			val mediaType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".toMediaType()
			val requestBody = MultipartBody.Builder().setType(MultipartBody.FORM).apply {
				files.forEach { (name, content) ->
					addFormDataPart("file[]", name, content.toRequestBody(mediaType))
				}
			}.build()
			val request = Request.Builder()
				.url(endpoint)
				.post(requestBody)
				.build()
			val response = client.newCall(request).execute()
			if (response.isSuccessful) {
				return unzipInputStream(response.body!!.byteStream())
			} else {
				throw ClientException("Bad response: " + response)
			}
		}

		/**
		 * Lists the (input file name, message) of the entries under `field` ('error' or 'warning')
		 * in the `response` entries of index.json.
		 */
		private fun conversionMessages(node: JsonNode, field: String): List<Pair<String, String>> {
			fun unexpected(): Nothing = throw ClientException("unexpected JSON: $node")

			// a missing or null node counts as an empty array
			fun JsonNode.requireArrayOrMissing(): JsonNode =
					if (isMissingNode || isNull || isArray) this else unexpected()

			return node.path("response").requireArrayOrMissing().flatMap { response ->
				val file = response.get("file")?.asText() ?: unexpected()
				response.path(field).requireArrayOrMissing().map { entry ->
					file to (entry.get("message")?.asText() ?: unexpected())
				}
			}
		}

		/** Lists the conversion failures reported in the `response` entries of index.json. */
		fun conversionFailures(node: JsonNode): List<String> =
			conversionMessages(node, "error").map { (file, message) -> "$file: $message" }

		/**
		 * Lists the warnings of conversions that succeeded, reported in the `response` entries
		 * of index.json. A message of several lines is split so that every line names its file.
		 */
		fun conversionWarnings(node: JsonNode): List<String> =
			conversionMessages(node, "warning").flatMap { (file, message) ->
				message.lines().filter { it.isNotBlank() }.map { "$file: $it" }
			}

		fun requireSuccessfulConversion(node: JsonNode) {
			val failures = conversionFailures(node)
			if (failures.isNotEmpty()) {
				throw ClientException("Conversion failed:\n${failures.joinToString("\n")}")
			}
		}

		@OptIn(ExperimentalCoroutinesApi::class)
		fun listFilesInStorage(ossNode: EntityNode): Flow<String> = channelFlow {
			filesInStorage(ossNode).flowOn(Dispatchers.IO).collect { file -> launch {
				file.node.entry.let {
					try {
						Pair(it.listRevisions().size, Instant.ofEpochMilli(it.getMeta()?.lastModified() ?: 0L))
					} catch (e: com.assemblogue.plr.io.EntryNotFoundException) {
						Pair(-1, Instant.ofEpochMilli(0L))
					}
				}.let { (ver, date) ->
					send("${file.linkName} v$ver $date ${generateOssId(file)} ${shortMap(file.labels)}")
				}
			} }
		}.flowOn(Dispatchers.Default)

		fun findConfigOrCreate(file: File, defaults: Map<String, String>): Properties {
			return if (file.exists()) {
				Properties().also{ props ->
					props.load(file.reader())
					defaults.forEach{ (k, v) ->
						if (props.getProperty(k) == null) {
							props.setProperty(k, v)
						}
					}
				}
			} else {
				Properties().also { props ->
					defaults.forEach{ (k, v) ->
						props.setProperty(k, v)
					}
					props.store(file.writer(), "Configuration for $Client")
				}
			}
		}

		fun hasEmptyContent(file: FileToUpload): Boolean {
			if (file.content.isEmpty()) {
				return true
			}
			if (file.linkName == "ontology") {
				val tree = readJsonTreeFromString(file.content)
				return tree.get("defines").elements().asSequence().toList().isEmpty()
			}
			if (file.linkName == "restriction") {
				val tree = readJsonTreeFromString(file.content)
				return tree.get("restriction").get("defines").elements().asSequence().toList().isEmpty()
			}
			return false
		}

		private fun putNewFileToStorage(ossNode: EntityNode, file: FileToUpload, id: String) {
			val fileNode = ossNode.newFile(file.linkName, file.format, true)
			fileNode.put(file.content.toByteArray())
			fileNode.titleValueMap = file.labels
			fileNode.peerEntity.newLiteral(PROP_OSS_ID).value = id
		}

		fun selectIdFromStorageList(plr: PLR): String {
			val list = plr.listStorages()
			return if (list.isEmpty()) {
				println(res.format("enter_new_id"))
				readLine()!!
			} else {
				list.forEachIndexed { index, s ->
					println("[$index] ${s.typeName}:${s.userId}")
				}
				println(res.format("select_or_enter_new_id", 0, list.size - 1))
				val line = readLine()!!
				try {
					val sel = line.toInt()
					"${list[sel].typeName}:${list[sel].userId}"
				} catch (e: NumberFormatException) {
					line
				}
			}
		}

		fun findExportUrl(url: String): String {
			return url.replace(Regex("(https://docs\\.google\\.com/spreadsheets/.*)/(edit|view)([#\\?].*|)"), "$1/export")
		}

		fun findOntologyName(bytes: ByteArray): Result<String> = runCatching {
			val text = WorkbookFactory.create(bytes.inputStream()).use { wb ->
				wb.getSheetAt(0)?.getRow(0)?.getCell(0)?.stringCellValue
			}
			// The first cell is expected to look like "<label> <ontology name> ...".
			text?.trim()?.split(Regex("\\s+"), 3)?.getOrNull(1)?.takeIf { it.isNotEmpty() }
				?: throw ClientException("Ontology name not found in the first cell: ${text.orEmpty().ifEmpty { "(empty)" }}")
		}

		fun readJsonTreeFromString(s: String) = ObjectMapper().readTree(s)

		/** Map for display: each key and each value is cut to [max] characters. */
		fun shortMap(labels: Map<String, String>, max: Int = 30): String {
			fun cut(s: String) = if (s.length > max) s.take(max) + "…" else s
			return labels.entries.associate { (k, v) -> cut(k) to cut(v) }.toString()
		}

		@JvmStatic
		fun main(args: Array<String>) = runBlocking {
			var returnCode = 0
			val plr = PLR.createBuilder<PLR.Builder>().build()
			val props = findConfigOrCreate(
				File("config.properties"),
				mapOf(
					"plr.oss.endpoint" to "https://osspublish.fly.dev/convert",
					"verbose" to "false")
			)
			val plrId = props.getProperty("plr.id") ?: selectIdFromStorageList(plr)
			val passphrase = props.getProperty("plr.passphrase")
			val verbose = props.getProperty("verbose").toBoolean()
			val authenticate = props.getProperty("plr.forceAuth").toBoolean()

			println(res.format("using_endpoint_url", props.getProperty("plr.oss.endpoint")))

			try {
				val storage = authenticateAndGetStorage(plr, plrId, passphrase, authenticate)!!
				val root = plr.getPublicRoot(storage)
				storage.searchNodeFiles()
				root.syncAndWait()
				val ossNode = getPropOssOrCreate(root)

				if (args.isNotEmpty()) {
					// TODO: A failure in one argument should not stop the others.
					args.forEach { arg ->
						val fileEntries = when {
							arg.startsWith("http") -> {
								val client = OkHttpClient()

								val request = Request.Builder()
									.url(findExportUrl(arg))
									.get()
									.build()
								val response = client.newCall(request).execute()
								val responseBody = response.body
								if (responseBody == null || responseBody.contentType().toString() != "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet") {
									println(res.format("spreadsheet_not_retrieved", arg))
									throw ClientException("Spreadsheet not retrieved: " + arg)
								}
								val bytes = responseBody.bytes()
								val ontologyName = findOntologyName(bytes)
									.onFailure { println(res.format("ontology_name_not_found", arg)) }
									.getOrThrow()
								convertUsingOnlineService(
									bytes,
									ontologyName + ".xlsx",
									props.getProperty("plr.oss.endpoint").toHttpUrl()
								)
							}
							arg.endsWith(".xlsx") || arg.endsWith(".csv") -> convertUsingOnlineService(
								File(arg).readBytes(),
								File(arg).name,
								props.getProperty("plr.oss.endpoint").toHttpUrl()
							)
							arg.endsWith(".zip") -> unzipFile(File(arg))
							else -> {
								println(res.format("file_not_supported", arg))
								throw ClientException("File not supported: " + arg)
							}
						}
						if (fileEntries["index.json"] == null) {
							throw ClientException("index.json is missing: ${arg}, ${fileEntries.keys}")
						}

						val index = readJsonTreeFromString(fileEntries["index.json"]!!)
						conversionWarnings(index).forEach { System.err.println(it) }
						requireSuccessfulConversion(index)
						val filesToUpload = filesToUpload(index, fileEntries).associate { Pair(generateOssId(it, storage.userId), it) }
						val filesInStorage = filesInStorage(ossNode).toList().associate { x -> Pair(normalizeOssId(generateOssId(x)), x) }
						if (filesToUpload.isEmpty()) {
							throw ClientException("No file found")
						}
						if (filesToUpload.all { (_, file) -> hasEmptyContent(file) }) {
							println(res.format("empty_content", filesToUpload.values.joinToString(", ") { shortMap(it.labels) }))
						}
						filesToUpload.forEach { (id, file) ->
							if (filesInStorage.contains(normalizeOssId(id))) {
								println(res.format("overwriting", shortMap(file.labels), id))
								filesInStorage.getValue(normalizeOssId(id)).node.let { n ->
									if (n.get().readBytes().contentEquals(file.content.toByteArray())) {
										println(res.format("skipped_unchanged", shortMap(file.labels)))
									} else {
										n.put(file.content.toByteArray())
									}
								}
							} else {
								println(res.format("new_file", shortMap(file.labels), id))
								putNewFileToStorage(ossNode, file, id)
							}
						}
					}
					ossNode.syncAndWait()
					if (verbose) {
						listFilesInStorage(ossNode).collect(::println)
					}
				} else {
					println(res.format("accessing_account", plrId))
					if (verbose) {
						println(Instant.ofEpochMilli(ossNode.meta.lastModified()))
						ossNode.entry.getSharingUsers().forEach {
							println(it)
						}
					}
					println("-----")
					listFilesInStorage(ossNode).collect(::println)
					println("-----")
				}
			} catch (e: Exception) {
				e.printStackTrace()
				returnCode = 1
			} finally {
				plr.destroy()
				kotlin.system.exitProcess(returnCode)
			}
		}
	}
}
