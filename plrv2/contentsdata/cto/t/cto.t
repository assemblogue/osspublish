#! /usr/bin/perl
use strict;
use IPC::Open2;
use POSIX ':sys_wait_h';
use File::Temp qw/tempdir/;
use JSON::Parse 'json_file_to_perl';
use Test::More tests => 126;

sub run_command {
	my $command = shift;
	my $content = shift;
	my $dir = shift;
	my $prefix = shift;
	# 残りの引数はそのまま渡す（使い方の誤りの試験）。エラーの文は $dir/$prefix.err に残す
	my $pid = open2(my $child_in, my $child_out, join(' ', "$^X ./$command $dir/$prefix $prefix", @_, "2>$dir/$prefix.err")) or die "$!";
	print $child_out $content;
	close $child_in;
	close $child_out;
	waitpid $pid, 0;
	return $dir;
}

my $dir = tempdir('/tmp/plrtest_XXXX');

{
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_hyphen');
	"]O Family
	ja:家族;Family",\オントロジー,,,
	"Nuclear-Family
	ja:核家族;nuclear family",child ja:子;child,Person,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_hyphen.jsonld");
	my $val = [$p->{'defines'}->[0]->{'@id'}, $p->{'defines'}->[1]->{'@id'}];
	is_deeply([sort @$val],
						[sort ('#child', '#Nuclear-Family')],
						'class name with hyphen');
}

{
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_abbrev1');
	"]O Family ja:家族;Family",\オントロジー,,,
	"Nuclear-Family ja:核家族;nuclear family|NF|"
	EOD
	my $p = json_file_to_perl("$dir/plrTest_abbrev1.jsonld");
	my $val = $p->{'defines'}->[0]->{'abbrev'};
	is_deeply($val,
						{'' => 'NF'},
						'abbrev');
}

{
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_abbrev2');
	"]O Family ja:家族;Family",\オントロジー,,,
	"Nuclear-Family ja:核家族;nuclear family|%|"
	EOD
	my $p = json_file_to_perl("$dir/plrTest_abbrev2.jsonld");
	my $val = $p->{'defines'}->[0]->{'abbrev'};
	is_deeply($val,
						{'' => ''},
						'empty abbrev');
}

{
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_reserved');
	"]O Family ja:家族;Family",\オントロジー,,,
	"Nuclear-Family ja:核家族;nuclear family",child,PlrId,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_reserved.jsonld");
	my $val = $p->{'defines'}->[1];
	is_deeply($val, {
		'domain' => '#Nuclear-Family',
		'@type' => 'ObjectProperty',
		'range' => 'PlrId',
		'@id' => '#child'
	}, 'reserved class');
}

{
	# "| 属性" の右隣のカラムは、直近のクラスのその属性の値
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_classvalue');
	"]O Calc ja:計算;Calc",\オントロジー,,,
	Atom,builtInFunction(1,string,,
	,compensatesWith=1,Atom,,
	Constraint,,,,
	,Equal =,| builtInFunction,Equal,
	,Undo,,,
	,Order,| compensatesWith,Undo,
	,,,Other,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_classvalue.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	# 鍵は # 付きの属性 ID（読む側でオントロジーの ID が前に付かないように）
	is($d{'#Equal'}->{'#builtInFunction'}, 'Equal', 'class property value (string)');
	ok(!exists($d{'#Equal'}->{'builtInFunction'}), 'class property value has no bare key');
	# ObjectProperty の値は ID。前の行から引き継いだ "| 属性" は値を書き直さない
	is_deeply($d{'#Order'}->{'#compensatesWith'}, {'@id' => '#Undo'},
						'class property value (object), not overwritten by carried column');
}

{
	# 属性の定義が値より後の行にあっても、ObjectProperty なら ID にする
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_classvalue_later');
	"]O Calc ja:計算;Calc",\オントロジー,,,
	Constraint,,,,
	,Order,| compensatesWith,Undo,
	,Undo,,,
	Atom,compensatesWith=1,Atom,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_classvalue_later.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply($d{'#Order'}->{'#compensatesWith'}, {'@id' => '#Undo'},
						'class property value (object), property defined later');
}

{
	# 値域が数なら数で書く（"0" も値）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_classvalue_number');
	"]O Calc ja:計算;Calc",\オントロジー,,,
	Atom,count(1,integer,,
	Constraint,,,,
	,Zero,| count,0,
	EOD
	open(my $f, '<', "$dir/plrTest_classvalue_number.jsonld") or die "$!";
	my $text = do { local $/; <$f> };
	like($text, qr/"#count"\s*:\s*0\b/, 'class property value "0" as a number');
}

{
	# 前の行から引き継いだ値のカラムは、属性やクラスとして読み直さない
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_classvalue_carried');
	"]O Calc ja:計算;Calc",\オントロジー,,,,
	Atom,builtInFunction(1,string,,,
	Constraint,,,,,
	,Equal =,| builtInFunction,equal,,
	,,,,Deeper,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_classvalue_carried.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	ok(!exists($d{'#equal'}), 'carried value column is not read as a property');
}

{
	# 系の予約属性は、シートに宣言が無くても文字列として書く（宣言は系の側にある）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_reserved_property');
	"]O Calc ja:計算;Calc",\オントロジー,,,
	Constraint,,,,
	,Equal =,| builtInFunction,equal,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_reserved_property.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is($d{'#Equal'}->{'#builtInFunction'}, 'equal',
		 'reserved property value without declaration');
	ok(!exists($d{'#builtInFunction'}), 'reserved property is not declared');
}

{
	# 系の予約属性 linkPath（plrDart の追記R971・R972）：arg1 から arg2 へたどる属性の
	# ID を空白で区切って並べ、逆向きの属性には - を付ける。JSON-LD では歩みの @list に
	# し、歩みは SHACL の属性の道の形（順向きは # 付きの ID、逆向きは inversePath で
	# 包む）にする。道の属性に表の中のラベルの定義が無ければ（系の属性 truthValue など）、
	# ラベルの無い属性として知らせ、変換は続ける
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_link_path');
	"]O DG ja:議論;DG",\オントロジー,,,
	Issue,conjSubIssue ja:連言の下位;conj sub,Issue,,
	Answer,isTrue ja:真か;is true,boolean,,
	GraphRelation,,,,
	,ConjSubIssue,| linkPath,conjSubIssue,
	,Then,| linkPath,truthValue -isTrue,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_link_path.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply($d{'#ConjSubIssue'}->{'#linkPath'},
						{'@list' => [{'@id' => '#conjSubIssue'}]},
						'linkPath of one step');
	# truthValue は系の属性、isTrue はシートの属性
	is_deeply($d{'#Then'}->{'#linkPath'},
						{'@list' => [{'@id' => '#truthValue'},
												 {'inversePath' => {'@id' => '#isTrue'}}]},
						'linkPath of two steps with an inverse one');
	ok(!exists($d{'#linkPath'}), 'linkPath is not declared');
	my $err = errorText('plrTest_link_path');
	like($err, qr/Warning: property `truthValue' .*has no label/, 'linkPath: a property without a label is warned');
	unlike($err, qr/`(conjSubIssue|isTrue)' .*has no label/, 'linkPath: properties labelled in the sheet are not warned');
}

{
	# 系の予約属性 bgColor（ノードの塗りの色 #RRGGBB）・shape（ノードの形 rect・round・ellipse）：セマンティックエディタが
	# クラスのノードを描く形（plrDart の決め d215）。宣言が無くても文字列のまま書き、宣言はしない
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_node_style');
	"]O DG ja:議論;DG",\オントロジー,,,
	Issue ja:論点;Issue,| bgColor,#FFE0B2,
	,| shape,ellipse,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_node_style.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply([$d{'#Issue'}->{'#bgColor'}, $d{'#Issue'}->{'#shape'}], ['#FFE0B2', 'ellipse'], 'bgColor and shape on a class');
	ok(!exists($d{'#bgColor'}) && !exists($d{'#shape'}), 'bgColor and shape are not declared');
}

{
	# 系の予約属性 externalSource（その型を検索する外の問い合わせ先の名前：plrDart の追記d199）。宣言が無くても
	# 文字列のまま書き、宣言はしない（宣言は系のメタオントロジーの ONTO1 にある）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_external_source');
	"]O KB ja:購買;KB",\オントロジー,,,
	CatalogItem ja:商品;catalog item,itemName(1 ja:商品名;item name,string,
	,| externalSource,kobuyCatalog,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_external_source.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is($d{'#CatalogItem'}->{'#externalSource'}, 'kobuyCatalog', 'externalSource on a class');
	ok(!exists($d{'#externalSource'}), 'externalSource is not declared');
	unlike(errorText('plrTest_external_source'), qr/`externalSource' .*has no label/,
		'externalSource: a reserved property is not warned as a property without a label');
}

# bgColor・shape の値の形が違う、属性に書くと、エラー（出力を作らない）
foreach my $case (
	['plrTest_bgcolor_bad', "Issue,| bgColor,orange,\n", 'bgColor not #RRGGBB', qr/`\| bgColor' at line 2 must be #RRGGBB/],
	['plrTest_shape_bad', "Issue,| shape,circle,\n", 'shape not rect, round or ellipse', qr/`\| shape' at line 2 must be rect, round or ellipse/],
	['plrTest_shape_on_property', "Issue,note,string,| shape,rect,\n", 'shape on a property', qr/class-level property `\| shape' on a property/],
) {
	my ($prefix, $row, $name, $text) = @$case;
	run_command('cto.pl', "\"]O DG ja:議論;DG\",\\オントロジー,,,\n$row", $dir, $prefix);
	ok($? != 0 && !-e "$dir/$prefix.jsonld", "error: $name");
	like(errorText($prefix), $text, "error text: $name");
}

# linkPath の道の属性の所に、表でクラスとして定義した名前を書くとエラー（出力を作らない）
foreach my $case (
	['plrTest_link_path_class', ",Cls,| linkPath,Issue,\n", 'class in linkPath'],
) {
	my ($prefix, $row, $name) = @$case;
	run_command('cto.pl',
		"\"]O DG ja:議論;DG\",\\オントロジー,,,\nIssue,conjSubIssue,Issue,,\nGraphRelation,,,,\n$row",
		$dir, $prefix);
	ok($? != 0 && !-e "$dir/$prefix.jsonld", "error: $name");
}

# linkPath の道に、表に定義の無い属性（書き誤り）を書くと、知らせて変換は続ける
run_command('cto.pl',
	"\"]O DG ja:議論;DG\",\\オントロジー,,,\nIssue,conjSubIssue ja:連言の下位;conj sub,Issue,,\nGraphRelation,,,,\n,Typo,| linkPath,conjSubIsue,\n",
	$dir, 'plrTest_link_path_typo');
ok($? == 0 && -e "$dir/plrTest_link_path_typo.jsonld", 'linkPath: an undefined property does not stop the conversion');
# 表に無い名前は、大文字で始まっても（系のクラス Constraint など）、綴りでは見分けず、ラベルの無い属性として
# 知らせて変換は続ける
run_command('cto.pl',
	"\"]O DG ja:議論;DG\",\\オントロジー,,,\nIssue,conjSubIssue ja:連言の下位;conj sub,Issue,,\nGraphRelation,,,,\n,SysCls,| linkPath,Constraint,\n",
	$dir, 'plrTest_link_path_sysclass');
ok($? == 0 && -e "$dir/plrTest_link_path_sysclass.jsonld", 'linkPath: a name not in the sheet does not stop the conversion even if it starts with a capital');
like(errorText('plrTest_link_path_sysclass'), qr/Warning: property `Constraint' .*has no label/, 'warning text: a name not in the sheet in linkPath');

# エラーの文が、どこを直せばよいかを言う
sub errorText {
	my ($prefix) = @_;
	open(my $f, '<:encoding(UTF-8)', "$dir/$prefix.err") or return '';
	local $/;
	return <$f>;
}
# クラス [$cls]（宣言）の、属性 [$prop] の Restriction（無ければ undef）
sub restrictionOf {
	my ($cls, $prop) = @_;
	foreach my $r (@{$cls->{'subClassOf'} || []}) {
		return $r if (ref($r) eq 'HASH' && ($r->{'onProperty'} // '') eq $prop);
	}
	return undef;
}
# - だけの歩みは「- の後に属性が無い」
run_command('cto.pl',
	"\"]O DG ja:議論;DG\",\\オントロジー,,,\nIssue,conjSubIssue,Issue,,\nGraphRelation,,,,\n,Dash,| linkPath,conjSubIssue -,\n",
	$dir, 'plrTest_link_path_dash');
like(errorText('plrTest_link_path_dash'), qr/no property after `-'/, 'error text: "-" without a property');
like(errorText('plrTest_link_path_typo'), qr/Warning: property `conjSubIsue' .*has no label/, 'warning text: undefined property in linkPath');
like(errorText('plrTest_link_path_class'), qr/class `Issue' in `\| linkPath'/, 'error text: class in linkPath');
# ほかのオントロジーは読まない：3つ目からの引数は使い方の誤り
run_command('cto.pl', "\"]O DG ja:議論;DG\",\\オントロジー,,,\n", $dir, 'plrTest_extra_args', 'Base.jsonld');
ok($? != 0 && !-e "$dir/plrTest_extra_args.jsonld", 'error: an extra argument');

# 値の無い "| 属性" はエラー（出力を作らない）。書き違いの属性は、ラベルの無い属性として知らせる（下の試験）
foreach my $case (
	['plrTest_classvalue_empty', ",Empty,| count,,\n", 'empty value'],
	['plrTest_classvalue_last', ",Last,| count\n", '"| property" as the last column'],
) {
	my ($prefix, $row, $name) = @$case;
	run_command('cto.pl',
		"\"]O Calc ja:計算;Calc\",\\オントロジー,,,\nAtom,count(1,integer,,\nConstraint,,,,\n$row",
		$dir, $prefix);
	ok($? != 0 && !-e "$dir/$prefix.jsonld", "error: $name");
}

{
	# A 列の予約クラス名（ラベル付きでも）は組込みのクラスを指す。宣言せず、
	# 続く属性の domain にする。前の行の属性の値域の続きとして読まない（osspublish#3）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_reserved_decl');
	"]O Family ja:家族;Family",\オントロジー,,,
	"Task ja:タスク;Task",,,
	,"notificationLeadTime ja:通知リードタイム;notification lead time",duration,,
	"Channel ja:チャネル;Channel",channelSetting,,,
	DataSetting,dataSettingNote,string,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_reserved_decl.jsonld");
	my %byId = map { ($_->{'@id'} // '') => $_ } @{$p->{'defines'}};
	is($byId{'#notificationLeadTime'}->{'range'}, 'duration', 'range of the property on the previous row is kept');
	ok(!exists($byId{'#Channel'}) && !exists($byId{'Channel'}), 'Channel in column A is not declared');
	is($byId{'#channelSetting'}->{'domain'}, 'Channel', 'property after it belongs to the built-in Channel');
	is($byId{'#dataSettingNote'}->{'domain'}, 'DataSetting', 'property after DataSetting belongs to the built-in DataSetting');
	my $c = json_file_to_perl("$dir/plrTest_reserved_declContext.jsonld");
	ok(!exists($c->{'@context'}->[1]->{'Channel'}), 'Channel is not in the context');
}

{
	# aiPrompt（系の予約属性。言語ごとの文字列：plrDart の追記d60）——"| aiPrompt" の行ごとに1つの言語。
	# tooltip と同じ形で、「ja:」と改行の後が本文、言語の無い値は「:」と改行で始まり鍵は ''。鍵は # 付き
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_aiprompt');
	"]O Shelter ja:避難所;Shelter",\オントロジー,,,
	"ShelterSupport ja:避難者支援;Shelter support",| aiPrompt,"ja:
	Ask gently, one field at a time",
	,| aiPrompt,"en:
	Ask one field at a time",
	"Plain ja:素;Plain",| aiPrompt,":
	no language",
	EOD
	my $p = json_file_to_perl("$dir/plrTest_aiprompt.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply($d{'#ShelterSupport'}->{'#aiPrompt'},
						{'ja' => 'Ask gently, one field at a time', 'en' => 'Ask one field at a time'},
						'aiPrompt: one language per row');
	is_deeply($d{'#Plain'}->{'#aiPrompt'}, {'' => 'no language'}, 'aiPrompt without language');
	ok(!exists($d{'#ShelterSupport'}->{'aiPrompt'}), 'aiPrompt has no bare key');
}

{
	# token（言語を持たない文字列：plrDart の追記d61）は予約語で、値域にそのまま書ける。ほかの XML Schema の
	# 文字列の型（normalizedString など）は、これまでどおり string で代えるよう知らせる
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_token');
	"]O Codes ja:コード;Codes",\オントロジー,,,
	"Item ja:品目;Item","code ja:コード;code",token,,
	,"note ja:注;note",normalizedString,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_token.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is($d{'#code'}->{'range'}, 'token', 'token: a reserved datatype');
	unlike(errorText('plrTest_token'), qr/`token'/, 'token: no warning');
	like(errorText('plrTest_token'), qr/`normalizedString' .*\(use string\)/, 'normalizedString: still told to use string');
}

{
	# データ型の値域を持つ属性に、続くクラスを値域として重ねようとしたら、その旨を知らせる
	# （checkReservedWord が引数を照らす。前は呼んだ所の $_ を照らし、この判定がいつも偽だった）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_range_twice');
	"]O Shop ja:店;Shop",\オントロジー,,,
	"Item ja:品目;Item","weight ja:重さ;weight",decimal,"Unit ja:単位;Unit",
	EOD
	like(errorText('plrTest_range_twice'), qr/Property #weight is DatatypeProperty that already have a range\.$/m,
		'a class after a datatype range: told that the property already has a datatype range');
}

# "| 属性" の属性が表に無いとき（系の onto34 など。osspublish #9 の (b)、橋田さんの決め 2026-11-24）：
# ほかの名前と同じく、ラベルの無い属性として知らせて書く。値の綴りがクラスの名前の形なら ID、ほかは文字列
{
	# "| 属性" は、この行で直近のクラスか属性の宣言に書く。前の行から引き継いだ属性のカラムの
	# 後にも書ける。ただし属性指定の属性（集まりの種類 onto34）は、属性の宣言でなく、その行で
	# その属性を持つクラスの、その属性の Restriction に書く（plrDart の追記d217：集まりの種類は
	# クラスの属性指定ごと。R979 の「属性に書く」を改めた）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_property_value');
	"]O W ja:作業場;W",\オントロジー,,,
	"Workplace ja:作業場;Workplace","rule ja:規則;rule","Rule ja:規則;Rule",,
	,"order ja:順;order",| onto34,_onto340,
	,"count(1 ja:数;count",integer,| onto34,_onto342,
	,"note ja:注;note",string,| memo,plain text,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_property_value.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply([restrictionOf($d{'#Workplace'}, '#order')->{'#onto34'},
						 restrictionOf($d{'#Workplace'}, '#count')->{'#onto34'}],
						[{'@id' => '#_onto340'}, {'@id' => '#_onto342'}],
						'onto34 on a property (same row, after the range): written to the restriction of the class');
	ok(!exists($d{'#order'}->{'#onto34'}) && !exists($d{'#count'}->{'#onto34'}),
		 'onto34 is not written to the property');
	is(restrictionOf($d{'#Workplace'}, '#count')->{'maxCardinality'}, 1,
		 'onto34 is written to the same restriction as the cardinality');
	ok(!exists($d{'#Workplace'}->{'#onto34'}) && !exists($d{'#Rule'}->{'#onto34'}),
		 'property value is not written to the class');
	is($d{'#note'}->{'#memo'}, 'plain text', 'a value not in the form of a class name is a string');
	my $err = errorText('plrTest_property_value');
	like($err, qr/Warning: property `onto34' .*has no label/, 'a property not in the sheet is warned');
	like($err, qr/Warning: class `_onto340' .*has no label/, 'a value not in the sheet is warned');
}

{
	# 前の行から引き継いだ属性のカラムの後の "| 属性" も、その属性に書く
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_property_value_carried');
	"]O W ja:作業場;W",\オントロジー,,,
	"Workplace ja:作業場;Workplace","rule ja:規則;rule","Rule ja:規則;Rule",,
	,,| onto34,_onto340,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_property_value_carried.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply(restrictionOf($d{'#Workplace'}, '#rule')->{'#onto34'}, {'@id' => '#_onto340'},
						'onto34 after a carried property column: written to the restriction of the carried class');
	ok(!exists($d{'#rule'}->{'#onto34'}), 'carried: not written to the property');
	ok(!exists($d{'#Rule'}->{'#onto34'}), 'carried: not written to the range class');
}

# elementProperty・elementTransitive は予約属性でない（plrDart の追記R983 でやめた）。
# 表に宣言が無ければ、ほかの属性と同じく、ラベルの無い属性として知らせる
run_command('cto.pl',
	"\"]O Org ja:組織;Org\",\\オントロジー,,,\n\"Group ja:群;Group\",\"groupMember ja:構成員;member\",\"Person ja:人;Person\",,\n,,| elementTransitive,true,\n",
	$dir, 'plrTest_element_removed');
like(errorText('plrTest_element_removed'), qr/Warning: property `elementTransitive' .*has no label/,
	'elementTransitive is no longer reserved');

{
	# ObjectProperty の値が選択肢なら、選択肢の1つ（選択肢のクラスの下位）を書ける
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_selector_value');
	"]O W ja:作業場;W",\オントロジー,,,
	Prop,kind(1,_ordered ja:列;ordered,,
	,,_set ja:集合;set,,
	Workplace,rule,Rule,,
	,,| kind,_set,
	Rule,,,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_selector_value.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply($d{'#rule'}->{'#kind'}, {'@id' => '#_set'}, 'selector value');
}

# エラー（出力を作らない）：
# * 選択肢を値域に持つ属性に、選択肢でない値を書く
# * クラスレベルの予約属性を、属性の宣言に書く
# * "| 属性" の属性の所に、表でクラスとして定義した名前を書く
# * 定義域が属性の集まり（ONTO3）の属性を、クラスに書く／定義域がクラスの集まり（ONTO1）の属性を、属性に書く
# * 属性指定の属性（onto34 と、表で定義した定義域が ONTO4 かその下位の属性）を、クラスの下の属性でない所に書く
#   （specRestrictionOf）：クラスに直に書く（同じ行で値域のクラスの後に書くのも、直近の宣言がその値域のクラスなので
#   これに当たる。組込みのクラスに直に書くのも）／クラスの無い属性に書く／組込みのクラスの属性に書く
foreach my $case (
	['plrTest_value_undef', ",,| kind,_sett,\n", 'value not defined in the selector'],
	['plrTest_value_not_option', ",,| kind,Rule,\n", 'value outside the selector'],
	['plrTest_property_value_reserved', ",count(1,integer,| builtInFunction,equal,\n", 'class-level property on a property'],
	['plrTest_property_value_class', ",,| Rule,abc,\n", 'class in "| property"'],
	['plrTest_meta_on_class', "Other,| onto34,_onto340,\n", 'onto34 (per class restriction) on a class'],
	['plrTest_meta_no_class', "order,| onto34,_onto340,\n", 'onto34 on a property without a class'],
	['plrTest_spec_after_range_class', ",order,Rule,| onto34,_onto340,\n", 'onto34 after a range class on the same row'],
	['plrTest_spec_on_builtin_class', "Channel,| onto34,_onto340,\n", 'onto34 on a built-in class'],
	['plrTest_spec_on_builtin_property', "Channel,channelSetting,| onto34,_onto340,\n", 'onto34 on a property of a built-in class'],
	['plrTest_spec_onto4_on_class', "ONTO4,kind4(1,_k0,,\nOther,| kind4,_k0,\n", 'a property with domain ONTO4 on a class'],
	['plrTest_meta_on_property', ",count(1,integer,| abstract,true,\n", 'class-level property on a property (by its domain)'],
) {
	my ($prefix, $row, $name) = @$case;
	run_command('cto.pl',
		"\"]O W ja:作業場;W\",\\オントロジー,,,\nProp,kind(1,_ordered ja:列;ordered,,\n,,_set ja:集合;set,,\n"
		. "ONTO3,onto34(1,_onto340,,\n,,_onto342,,\nONTO1,abstract,boolean,,\nWorkplace,rule,Rule,,\n$row",
		$dir, $prefix);
	ok($? != 0 && !-e "$dir/$prefix.jsonld", "error: $name");
}
like(errorText('plrTest_value_not_option'), qr/`Rule' is not in the range/, 'error text: value outside the selector');
like(errorText('plrTest_property_value_class'), qr/class `Rule' in `\| Rule'/, 'error text: class in "| property"');
like(errorText('plrTest_meta_on_class'), qr/`\| onto34' must be written under a property of a class at line 8/,
	'error text: onto34 on a class');
like(errorText('plrTest_meta_no_class'), qr/`\| onto34' must be written under a property of a class at line 8/,
	'error text: onto34 on a property without a class');
like(errorText('plrTest_spec_after_range_class'), qr/`\| onto34' must be written under a property of a class at line 8/,
	'error text: onto34 after a range class on the same row');
like(errorText('plrTest_spec_on_builtin_class'), qr/`\| onto34' must be written under a property of a class at line 8/,
	'error text: onto34 on a built-in class');
like(errorText('plrTest_spec_on_builtin_property'), qr/`\| onto34' on a property of built-in class `Channel' at line 8/,
	'error text: onto34 on a property of a built-in class');
like(errorText('plrTest_spec_onto4_on_class'), qr/`\| kind4' must be written under a property of a class at line 9/,
	'error text: a property with domain ONTO4 on a class');

{
	# 表で定義した属性指定の属性（定義域が ONTO4：Ontology.xlsx の onto34 の形。d217）も、クラスの Restriction に書く
	run_command('cto.pl',
		"\"]O W ja:作業場;W\",\\オントロジー,,,\nONTO4,onto34(1,_onto340,,\n,,_onto342,,\nWorkplace,order,| onto34,_onto340,\n",
		$dir, 'plrTest_meta_on_property_ok');
	my $p = json_file_to_perl("$dir/plrTest_meta_on_property_ok.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply(restrictionOf($d{'#Workplace'}, '#order')->{'#onto34'}, {'@id' => '#_onto340'},
						'onto34 defined in the sheet (domain ONTO4): written to the restriction of the class');
}

{
	# 下位のクラスで属性を書き直せば、その下位のクラスの Restriction に、クラスごとの集まりの種類を書ける。
	# 属性の定義域は上位のまま（共通の上位を探すので、自動生成の和のクラスはできない）。上位では宣言しない
	# （WorkPlace.xlsx の ontoCs：定型業務の設定は列、非定型業務の設定は集合。plrDart の追記d261）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_onto34_per_subclass');
	"]O W ja:作業場;W",\オントロジー,,,,
	"Setting ja:設定;Setting","schemas)1 ja:スキーマ;schemas","Schema ja:スキーマ;Schema",,,
	,"Fixed ja:定型;Fixed",schemas,,,
	,,,| onto34,_onto340,
	,"Free ja:非定型;Free",schemas,,,
	,,,| onto34,_onto342,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_onto34_per_subclass.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply([restrictionOf($d{'#Fixed'}, '#schemas')->{'#onto34'}, restrictionOf($d{'#Free'}, '#schemas')->{'#onto34'}],
						[{'@id' => '#_onto340'}, {'@id' => '#_onto342'}],
						'onto34 per subclass');
	ok(!exists(restrictionOf($d{'#Setting'}, '#schemas')->{'#onto34'}) && !exists($d{'#schemas'}->{'#onto34'}),
		 'per subclass: not written to the superclass nor the property');
	is($d{'#schemas'}->{'domain'}, '#Setting', 'per subclass: the domain stays the superclass');
}

{
	# 表で定義した属性で、定義域が ONTO4 の下位のもの（onto34 でない）も、属性指定の属性としてクラスの Restriction に書く。
	# Restriction は属性を読んだときにできたものに書き足し、同じ属性の Restriction を2つにしない
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_spec_domain_under_onto4');
	"]O W ja:作業場;W",\オントロジー,,,
	ONTO4,,,,
	,"ONTO4s ja:下位の属性指定;sub spec","kind4 ja:種;kind","_k0 ja:甲;k0",
	"Workplace ja:作業場;Workplace","order(1 ja:順;order",| kind4,_k0,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_spec_domain_under_onto4.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	is_deeply(restrictionOf($d{'#Workplace'}, '#order')->{'#kind4'}, {'@id' => '#_k0'},
						'a property with domain under ONTO4: written to the restriction of the class');
	ok(!exists($d{'#order'}->{'#kind4'}), 'a property with domain under ONTO4: not written to the property');
	is(scalar(grep { ref($_) eq 'HASH' && ($_->{'onProperty'} // '') eq '#order' } @{$d{'#Workplace'}->{'subClassOf'}}), 1,
		 'a property with domain under ONTO4: one restriction on the property');
}

{
	# 表が onto34 を定義域なしで書いても（WorkPlace.xlsx が retrieve の下位としてだけ書く行）、属性指定の属性として
	# クラスの Restriction に書く（osspublish#32 の試験から）
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_onto34_without_domain');
	"]O W ja:作業場;W",\オントロジー,,,
	"Workplace ja:作業場;Workplace","rule ja:規則;rule",| onto34,_onto340,
	"retrieve ja:取得;retrieve",,,,
	,"onto34 ja:集まりの種類;collection",,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_onto34_without_domain.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	# 値の形（文字列か {"@id"}）は、表の onto34 に値域が無いので、この試験では問わない（plrDart の読み手はどちらも読む）
	my $v = restrictionOf($d{'#Workplace'}, '#rule')->{'#onto34'};
	$v = $v->{'@id'} if (ref($v) eq 'HASH');
	is(defined($v) ? $v =~ s/^#//r : undef, '_onto340',
		 'onto34 defined in the sheet without a domain: written to the restriction of the class');
	ok(!exists($d{'#rule'}->{'#onto34'}), 'onto34 defined in the sheet without a domain: not written to the property');
}

{
	# クラスの右隣（間に属性の無い所）の予約クラスは、表のクラス #Channel を宣言し、上位を左のクラスと
	# 組込みのクラス（# を付けない Channel）にする（plrDart#511 の行12）。属性の右隣なら値域、
	# A 列なら組込みのクラスそのもの（宣言しない）のまま
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_reserved_sub');
	"]O Sys ja:系;Sys",\オントロジー,,,
	"ONTOc1 ja:チャネルの種類;channel kind","Channel ja:チャネル;Channel",,,
	"Task ja:タスク;Task","channelOf ja:チャネル;channel",Channel,,
	"Channel ja:チャネル;Channel",channelSetting,,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_reserved_sub.jsonld");
	my %byId = map { ($_->{'@id'} // '') => $_ } @{$p->{'defines'}};
	is($byId{'#Channel'}->{'@type'}, 'Class', 'reserved class under a class: #Channel is declared');
	is_deeply([sort map { $_->{'@id'} } @{$byId{'#Channel'}->{'subClassOf'} // []}], ['#ONTOc1', 'Channel'],
		'reserved class under a class: subclass of the class on its left and of the built-in');
	is($byId{'#Channel'}->{'label'}->{'ja'}, "\x{30C1}\x{30E3}\x{30CD}\x{30EB}", 'reserved class under a class: its label is read'); # チャネル
	is($byId{'#channelOf'}->{'range'}, 'Channel', 'reserved class after a property: still the range');
	ok(!exists($byId{'Channel'}) && $byId{'#channelSetting'}->{'domain'} eq 'Channel',
		'reserved class in column A: still the built-in');
	my $c = json_file_to_perl("$dir/plrTest_reserved_subContext.jsonld");
	ok(!exists($c->{'@context'}->[1]->{'Channel'}) && exists($c->{'@context'}->[1]->{'ONTOc1'}),
		'reserved class under a class: its name stays the built-in in the context');
}

{
	# 上位クラスは素の参照 {"@id": …} で書き、@type を添えない（plrDart の追記d119：参照に属性を添えない）。
	# 同じ属性を持つ3つのクラスは、自動で作る1つの上位クラスの下に入る
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_plainSuper');
	"]O Family ja:家族;Family",\オントロジー,,,
	"A ja:甲;A",name ja:名前;name,string,,
	"B ja:乙;B",name,string,,
	"C ja:丙;C",name,string,,
	EOD
	my $p = json_file_to_perl("$dir/plrTest_plainSuper.jsonld");
	my %byId = map { $_->{'@id'} => $_ } @{$p->{'defines'}};
	my $super = $byId{'#name'}->{'domain'};
	like($super, qr/^#_AutomaticGeneration_Super_/, 'plain super: the shared property has the generated super class as its domain');
	for my $c ('#A', '#B', '#C') {
		my @refs = grep { !exists $_->{'@type'} } @{$byId{$c}->{'subClassOf'}};
		is_deeply(\@refs, [{'@id' => $super}], "plain super: $c refers to the super class by a plain {\"\@id\"}");
	}
}

{
	# 定義域に2つ以上のクラスを書いたら、定義域はそれらのクラスの和（共通の上位にしない。橋田さんの決め 11/28）。
	# 和は自動生成クラスで表し、書いたクラスをその下位にする。一方が他方の下位なら、定義域は上位のクラス
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_domainUnion');
	"]O Family ja:家族;Family",\オントロジー,,,
	"Top ja:上;Top",,,,
	,"A ja:甲;A",name ja:名前;name,string,
	,"B ja:乙;B",name,string,
	,"D ja:丁;D",age ja:年齢;age,integer,
	,,"E ja:戊;E",age,integer
	EOD
	my $p = json_file_to_perl("$dir/plrTest_domainUnion.jsonld");
	my %byId = map { $_->{'@id'} => $_ } @{$p->{'defines'}};
	my $union = $byId{'#name'}->{'domain'};
	like($union, qr/^#_AutomaticGeneration_Super_/, 'domain union: the domain is a generated class, not the common super class Top');
	for my $c ('#A', '#B') {
		ok((grep { !exists $_->{'@type'} && $_->{'@id'} eq $union } @{$byId{$c}->{'subClassOf'}}),
		   "domain union: $c is a subclass of the generated class");
	}
	is($byId{'#age'}->{'domain'}, '#D', 'domain union: a class and its subclass give the super class itself');
}

{
	# 定義域の和のクラスの名前は、]O の行の id（オントロジーの id）と属性の id から作る。cto.pl の第1引数からは作らない
	# （osspublish のサーバは一時ファイルのパスを渡すので、第1引数は変換のたびに変わりうる）
	my $sheet = <<~'EOD';
	"]O ENT ja:エンタープライズ;Enterprise",\オントロジー,,,
	"A ja:甲;A",name ja:名前;name,string,,
	"B ja:乙;B",name,string,,
	EOD
	my @domains;
	for my $prefix ('plrTest_domainName1', 'plrTest_domainName2') {
		run_command('cto.pl', $sheet, $dir, $prefix);
		my $p = json_file_to_perl("$dir/$prefix.jsonld");
		my %byId = map { $_->{'@id'} => $_ } @{$p->{'defines'}};
		push(@domains, $byId{'#name'}->{'domain'});
	}
	is($domains[0], '#_AutomaticGeneration_Super_ENT_name', 'domain union name: made of the ]O id and the property id');
	is($domains[1], $domains[0], 'domain union name: the same sheet gives the same name whatever the first argument is');
	unlike($domains[0], qr/plrTest/, 'domain union name: the first argument is not in the name');
}

{
	# 系の予約属性 classValued（クラスを値にとる：値はそのクラスの下位クラス＝選択肢。plrDart の R1455。正本は系の
	# xlsx の宣言：橋田さんの決め 12/22）。宣言が無くても真偽値で書き、宣言はしない。値域の列に選択肢を並べた属性に
	# 書くと、その値域の和（_SelectorClass）の宣言になる。宣言の漏れと、宣言したクラスが持つ属性を知らせ、変換は続ける
	run_command('cto.pl', <<~'EOD', $dir, 'plrTest_class_valued');
	"]O WP ja:業務;WP",\オントロジー,,,
	"Shop ja:店;Shop",holiday ja:休日;holiday,Weekday ja:曜日;Weekday,_Monday ja:月曜日;Monday
	,,,_Tuesday ja:火曜日;Tuesday
	,,,| classValued,true
	,okButton ja:OK;OK,_ok ja:OK;OK,
	,,_noOk ja:なし;no OK,
	,,| classValued,true
	,rank ja:順位;rank,_first ja:一;first,
	,,_second ja:二;second,
	"Level ja:段階;Level",_low ja:低;low,,
	,_high ja:高;high,,
	"Status ja:状態;Status",| classValued,true,
	,note ja:注;note,string,
	,_open ja:開;open,,
	,_closed ja:閉;closed,reason ja:理由;reason,string
	EOD
	ok($? == 0 && -e "$dir/plrTest_class_valued.jsonld", 'classValued: the conversion goes on with warnings');
	my $p = json_file_to_perl("$dir/plrTest_class_valued.jsonld");
	my %d = map { ($_->{'@id'} => $_) } @{$p->{'defines'}};
	ok($d{'#Weekday'}->{'#classValued'}, 'classValued on a class');
	open(my $f, '<:encoding(UTF-8)', "$dir/plrTest_class_valued.jsonld");
	my $raw = do { local $/; <$f> };
	ok($raw =~ /"#classValued"\s*:\s*true/ && $raw !~ /"#classValued"\s*:\s*"/, 'classValued is written as a boolean, not a string');
	my $union = $d{'#okButton'}->{'range'};
	like($union, qr/^#_AutomaticGeneration_okButton_.*_SelectorClass$/, 'classValued: the range of okButton is a union of choices');
	ok($d{$union}->{'#classValued'} && !exists($d{'#okButton'}->{'#classValued'}),
	   'classValued on a property goes to the union of choices in its range');
	ok(!exists($d{'#classValued'}), 'classValued is not declared');
	my $err = errorText('plrTest_class_valued');
	unlike($err, qr/`classValued' .*has no label/, 'classValued: a reserved property is not warned as a property without a label');
	unlike($err, qr/`#Weekday'|`#okButton'/, 'classValued: declared classes are not warned');
	like($err, qr/Warning: the range of property `#rank' has only choices as subclasses \(#_first, #_second\) but is not declared `\| classValued'/,
	     'classValued: a union of choices without the declaration is warned');
	like($err, qr/Warning: class `#Level' has only choices as subclasses \(#_low, #_high\) but is not declared/,
	     'classValued: a class whose subclasses are all choices is warned without the declaration');
	like($err, qr/Warning: class `#Status' is declared `\| classValued' but has properties \(#note\): its values are instances/,
	     'classValued: a declared class with properties is warned');
	unlike($err, qr/`#_closed'/,
	       'classValued: a choice inheriting the declaration may have properties (a choice that is a node)');
	unlike($err, qr/`#_open'/, 'classValued: a choice without properties is not warned');
}

# classValued の値が真偽値でない、値域が選択肢の和でない属性に書くと、エラー（出力を作らない）
foreach my $case (
	['plrTest_class_valued_bad', "Level ja:段階;Level,| classValued,yes,\n", 'classValued not true',
	 qr/`\| classValued' at line 2 must be true/],
	['plrTest_class_valued_false', "Level ja:段階;Level,| classValued,false,\n", 'classValued false',
	 qr/`\| classValued' at line 2 must be true \(got `false'/],
	['plrTest_class_valued_on_property', "Shop ja:店;Shop,note ja:注;note,string,\n,,| classValued,true\n", 'classValued on a property without a union of choices',
	 qr/`\| classValued' on property `#note' at line 3: the range is not a union of choices/],
) {
	my ($prefix, $rows, $name, $text) = @$case;
	run_command('cto.pl', "\"]O WP ja:業務;WP\",\\オントロジー,,,\n$rows", $dir, $prefix);
	ok($? != 0 && !-e "$dir/$prefix.jsonld", "error: $name");
	like(errorText($prefix), $text, "error text: $name");
}

done_testing();
