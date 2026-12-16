# osspublish

## English summary

Tools for publishing ontologies (OSS) to a PLR account.

- `osscon-all.jar`: a command-line tool that places the OSS given on the command line at the right place in your own PLR account. It calls the conversion server below when needed.
- https://osspublish.fly.dev: a server that converts spreadsheets (xlsx) into a bundle (zip) of JSON-LD files.

The details are in Japanese below.

### Running the server locally

```sh
bundle install
bundle exec puma
```

### Running the server locally as a container

```sh
docker build -t osspublish .
docker run -e RACK_ENV=development -e PORT=18888 -p 18888:18888 -it osspublish
```

### Deploying to Fly

```sh
echo "PORT=8080\nRACK_ENV=production" | fly secrets import
fly launch
```

## 概要

オントロジーを配置するためのツールです。

[spreadsheet_format.md](https://github.com/assemblogue/plr-public/blob/main/ontology/spreadsheet_format.md)（plr-public）- スプレッドシートの書式の定義文書です。

osscon-all.jar - コマンドラインに渡したOSSを、自分のPLRアカウントの所定の位置に配置するツールです。必要に応じて下記のURLを呼び出します。

https://osspublish.fly.dev - スプレッドシート(xlsx)をJSONLDの束(zip)に変換する外部サーバーです。


## ビルド方法

osscon-all.jar を作成するには、JDK 21 を用意して、下記のコマンドを使ってください。PLR のライブラリ（`com.assemblogue.plr:lib-generic`）は、ビルドのときに assemblogue の Maven リポジトリから取ってきます。

    ./gradlew shadowJar

`build/libs/osscon-all.jar` ができます。

## 使用方法（外部サーバー利用）

config.properties ファイルに下記のような内容を用意してください（アカウント名は自分のものにしてください）。

    plr.id=googleDrive:you@example.com

スプレッドシート Sample.xlsx を引数とする場合は下記のようなコマンドで起動してください。

    java -jar osscon-all.jar Sample.xlsx

この方法を使うと、起動のたびに `osspublish.fly.dev` にアクセスします。

## 使用方法（ローカルサーバー利用）

config.properties ファイルに下記のような内容を用意してください（アカウント名は自分のものにしてください）。

    plr.oss.endpoint=http://localhost:18888/convert
    plr.id=googleDrive:you@example.com

下記のようなdockerコマンドを使うか、同様の環境を作ってサーバーを立ち上げてください（Dockerfile に詳細が書いてあります）。

    docker build -t osspublish . && docker run -e PORT=18888 -p 18888:18888 -it osspublish

スプレッドシート Sample.xlsx を引数とする場合は下記のようなコマンドで起動してください。

    java -jar osscon-all.jar Sample.xlsx

## 注意点

- Personaryでアカウントの初期設定が済んでいない場合は、してください。
- config.properties はカレントディレクトリに作成してください。
- OSSファイルを削除する機能がまだありません。下記のplrコマンドをお使いください。public root を開き、oss 以下にあるファイルから、削除したいものを探して削除してください。
  
  plr.zip, plr_manual.txt:
  https://drive.google.com/drive/u/0/folders/182s6nytpYtOHoNH-0ko6ggIV8otCMGoI
  
- 初回更新後に `EntryNotFoundException` が表示される場合は、おそらく作成自体は成功しています。
- タイムアウトが表示される場合、しばらく待ってからもう一度試してみてください。
- 認証エラーが続く場合、config.propertiesファイルに plr.forceAuth=true と書くと認証をやり直せます。
