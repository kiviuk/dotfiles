#!/usr/bin/env -S scala-cli run --

//> using scala "3.6.4"
//> using dep "com.softwaremill.sttp.client4::core:4.0.9"
//> using dep "com.softwaremill.sttp.client4::upickle:4.0.9"

import sttp.client4.*
import sttp.client4.httpclient.HttpClientSyncBackend
import upickle.default.write

import java.net.URI
import scala.collection.mutable.ArrayBuffer
import scala.io.Source
import scala.util.Try

object GistUpdate {
  private val GitHubTokenFile = "/Users/mobe/Tokens/GITHUB-TOKEN.txt"
  private val GitHubApiUrl = "https://api.github.com/gists"

  def main(args: Array[String]): Unit = {
    if (args.isEmpty || args.contains("--help") || args.contains("-h")) {
      printHelp()
      return
    }

    val (description, positionalArgs) = parseArgs(args)
    if (positionalArgs.isEmpty || positionalArgs.length > 2) {
      fail("Expected a Gist ID or URL, followed optionally by a filename.")
    }

    val gistId = parseGistId(positionalArgs.head) match {
      case Some(id) => id
      case None => fail("Could not determine a valid Gist ID from the supplied ID or URL.")
    }
    val filename = positionalArgs.lift(1)

    if (filename.isEmpty && description.isEmpty) {
      fail("Specify a filename to update its contents, --description to update the description, or both.")
    }
    filename.foreach { name =>
      if (name.trim.isEmpty) fail("Filename must not be empty.")
    }

    val newContent = filename.map { _ =>
      Source.fromInputStream(System.in, "UTF-8").mkString
    }

    val token = Try(Source.fromFile(GitHubTokenFile, "UTF-8").mkString.trim).getOrElse {
      fail(s"Could not read GitHub token from $GitHubTokenFile")
    }
    if (token.isEmpty) fail(s"$GitHubTokenFile is empty.")

    val body = ujson.Obj()
    description.foreach(value => body("description") = ujson.Str(value))
    for {
      name <- filename
      content <- newContent
    } {
      body("files") = ujson.Obj(name -> ujson.Obj("content" -> ujson.Str(content)))
    }

    val backend = HttpClientSyncBackend()
    try {
      val response = basicRequest
        .patch(uri"$GitHubApiUrl/$gistId")
        .header("Authorization", s"Bearer $token")
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28")
        .header("Content-Type", "application/json")
        .body(write(body))
        .response(asStringAlways)
        .send(backend)

      val responseBody = response.body
      if (response.code.code >= 200 && response.code.code < 300) {
        val gistUrl = Try(ujson.read(responseBody)("html_url").str).getOrElse(s"https://gist.github.com/$gistId")
        println("Gist updated successfully.")
        println(s"  URL: $gistUrl")
        filename.foreach(name => println(s"  Updated file: $name"))
        if (description.nonEmpty) println("  Updated description.")
      } else {
        println(s"Error: GitHub API returned HTTP ${response.code.code}.")
        if (responseBody.nonEmpty) println(responseBody)
        sys.exit(1)
      }
    } finally {
      backend.close()
    }
  }

  private def parseArgs(args: Array[String]): (Option[String], Seq[String]) = {
    val positional = ArrayBuffer.empty[String]
    var description: Option[String] = None
    var index = 0

    while (index < args.length) {
      args(index) match {
        case "--description" =>
          if (index + 1 >= args.length) fail("--description requires a value.")
          description = Some(args(index + 1))
          index += 2
        case arg if arg.startsWith("--") =>
          fail(s"Unknown option: $arg")
        case arg =>
          positional += arg
          index += 1
      }
    }
    (description, positional.toSeq)
  }

  private def parseGistId(value: String): Option[String] = {
    val candidate = if (value.contains("://")) {
      Try(new URI(value)).toOption.filter { uri =>
        Set("gist.github.com", "api.github.com").contains(Option(uri.getHost).getOrElse("").toLowerCase)
      }.flatMap { uri =>
        Option(uri.getPath).toSeq.flatMap(_.split("/").filter(_.nonEmpty)).lastOption
      }
    } else {
      Some(value.takeWhile(ch => ch != '?' && ch != '#').stripSuffix("/").split("/").lastOption.getOrElse(""))
    }

    candidate.filter(_.matches("(?i)[0-9a-f]{20,40}"))
  }

  private def fail(message: String): Nothing = {
    System.err.println(s"Error: $message\n")
    printHelp()
    sys.exit(2)
  }

  private def printHelp(): Unit = {
    println("""Usage:
  gist-update <gist-id-or-url> <filename> < new-content.txt
  cat new-content.txt | gist-update <gist-id-or-url> <filename>
  gist-update --description "New description" <gist-id-or-url>
  gist-update --description "New description" <gist-id-or-url> <filename> < new-content.txt

Update an existing GitHub Gist. When a filename is provided, it must match
an existing filename in the Gist; its content is replaced with stdin. If
--description is omitted, the existing description is left unchanged.

Arguments:
  <gist-id-or-url>  Gist ID, https://gist.github.com/<user>/<id>, or
                    https://api.github.com/gists/<id>
  <filename>        Existing filename to replace (reads all content from stdin)

Options:
  --description TEXT  Set the Gist description
  --help, -h          Show this help message

Examples:
  gist-update 741b66bfc43601dac96b484cecffc280 understanding-big-o-log-n.md < updated.md
  cat updated.md | gist-update https://gist.github.com/kiviuk/741b66bfc43601dac96b484cecffc280 understanding-big-o-log-n.md
  gist-update --description "Big O notes" 741b66bfc43601dac96b484cecffc280

Configuration:
  GitHub token: /Users/mobe/Tokens/GITHUB-TOKEN.txt
  The token must have Gists: write permission.
""")
  }
}
