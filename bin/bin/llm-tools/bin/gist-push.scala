#!/usr/bin/env -S scala-cli run --

//> using scala "3.6.4"
//> using dep "com.softwaremill.sttp.client4::core:4.0.9"
//> using dep "com.softwaremill.sttp.client4::upickle:4.0.9"
/**
  Usage:
  $ cat gist-push.scala | gist-push.scala -- gist-push.scala
**/
import sttp.client4._
import sttp.client4.httpclient.HttpClientSyncBackend
import upickle.default.{ReadWriter, macroRW, write, read}

import scala.io.{Source, StdIn}
import scala.util.Try
import java.awt.Desktop
import java.net.URI

case class GistFile(content: String)
object GistFile { implicit val rw: ReadWriter[GistFile] = macroRW }

case class GistRequest(description: String, public: Boolean, files: Map[String, GistFile])
object GistRequest { implicit val rw: ReadWriter[GistRequest] = macroRW }

case class GistResponse(html_url: String, id: String)
object GistResponse { implicit val rw: ReadWriter[GistResponse] = macroRW }

object GistPush {
  val GITHUB_TOKEN_FILE = "/Users/mobe/Tokens/GITHUB-TOKEN.txt"
  val GITHUB_API_URL = "https://api.github.com/gists"
  val DOCSI_SCRIPT = "/Users/mobe/Projects/llm-tools/docsi.py"

  def main(args: Array[String]): Unit = {
    val flags = args.filter(_.startsWith("--")).toSet
    val positionalArgs = args.filterNot(_.startsWith("--"))

    if (flags.contains("--help") || flags.contains("-h") || positionalArgs.isEmpty) {
      printHelp()
      sys.exit(0)
    }
    val filenameDesc = positionalArgs.head
    println(s"Using filename & description: '$filenameDesc'")

    val token = Try(Source.fromFile(GITHUB_TOKEN_FILE).mkString.trim).getOrElse {
      println(s"Error: Could not read GitHub token from $GITHUB_TOKEN_FILE")
      println(s"Please create $GITHUB_TOKEN_FILE next to the script with your GitHub Personal Access Token (with 'gist' scope).")
      sys.exit(1)
    }
    if (token.isEmpty) {
      println(s"Error: $GITHUB_TOKEN_FILE is empty.")
      sys.exit(1)
    }

    println("Enter text to upload to Gist (Ctrl+D to finish on a new line, or Ctrl+Z then Enter on Windows):")
    val contentFromStdin = LazyList.continually(StdIn.readLine()).takeWhile(_ != null).mkString("\n")

    val gistFile = GistFile(content = contentFromStdin)
    val gistRequest = GistRequest(
      description = filenameDesc,
      public = false,
      files = Map(filenameDesc -> gistFile)
    )

    val backend = HttpClientSyncBackend()
    try {
      val jsonBody = write(gistRequest)
      val request = basicRequest
        .post(uri"$GITHUB_API_URL")
        .header("Authorization", s"token $token")
        .header("Accept", "application/vnd.github.v3+json")
        .header("Content-Type", "application/json")
        .body(jsonBody)
        .response(asString)

      println("Uploading to GitHub Gist...")
      val response = request.send(backend)
      response.body match {
        case Right(body) =>
          Try(read[GistResponse](body)) match {
            case scala.util.Success(gistResponse) =>
              println(s"Gist created successfully!")
              println(s"  ID: ${gistResponse.id}")
              println(s"  URL: ${gistResponse.html_url}")
              Try {
                if (Desktop.isDesktopSupported && Desktop.getDesktop.isSupported(Desktop.Action.BROWSE)) {
                  Desktop.getDesktop.browse(new URI(gistResponse.html_url))
                  println("Opened in browser.")
                } else {
                  println("Could not open browser automatically. Please open the URL manually.")
                }
              }.recover {
                case e: Exception => println(s"Error opening browser: ${e.getMessage}")
              }

              // Generate docsify URL if --docsify flag is provided
              if (flags.contains("--docsi")) {
                runDocsi(gistResponse.html_url)
              }
            case scala.util.Failure(e) =>
              println("Error: Could not parse GitHub API response as JSON.")
              println(s"  Exception: ${e.getMessage}")
              println(s"  Raw body: $body")
          }
        case Left(errorMsg) =>
          println(s"Error: GitHub API returned error: $errorMsg")
      }
    } finally {
      backend.close()
    }
  }

  def runDocsi(gistUrl: String): Unit = {
    println("\nGenerating docsify URL...")
    Try {
      val process = new ProcessBuilder(DOCSI_SCRIPT, gistUrl)
        .redirectErrorStream(true)
        .start()
      val output = scala.io.Source.fromInputStream(process.getInputStream).mkString.trim
      process.waitFor()
      if (output.nonEmpty) {
        println(s"Docsify URL: $output")
        println("(Copied to clipboard)")
        // Open in browser
        Try {
          if (Desktop.isDesktopSupported && Desktop.getDesktop.isSupported(Desktop.Action.BROWSE)) {
            Desktop.getDesktop.browse(new URI(output))
            println("Opened docsify URL in browser.")
          } else {
            println("Could not open browser automatically.")
          }
        }.recover {
          case e: Exception => println(s"Error opening browser: ${e.getMessage}")
        }
      } else {
        println("Warning: docsi.py produced no output")
      }
    }.recover {
      case e: Exception =>
        println(s"Error running docsi.py: ${e.getMessage}")
    }
  }

  def printHelp(): Unit = {
    println("""Usage:
  scala-cli run gist-push.scala -- "<filename>" < file.txt
  echo "content" | scala-cli run gist-push.scala -- "<filename>"
  gist-push "<filename>" < file.txt            (wrapper script, if in PATH)
  echo "content" | gist-push "<filename>"       (wrapper script, pipe)

  # With --docsi flag (also generates docsify URL):
  scala-cli run gist-push.scala -- --docsi "<filename>" < file.txt
  echo "content" | scala-cli run gist-push.scala -- --docsi "<filename>"
  gist-push --docsi "<filename>" < file.txt
  echo "content" | gist-push --docsi "<filename>"

Create a private GitHub gist from stdin.

Arguments:
  <filename>  Name for the gist file (also used as description)

Options:
  --help, -h       Show this help message
  --docsi          Also generate docsify-this.net URL via docsi.py

Examples:
  scala-cli run gist-push.scala -- script.scala < script.scala
  echo "hello" | scala-cli run gist-push.scala -- greeting.txt
  gist-push "notes.txt" < notes.txt           # via wrapper (file redirect)
  echo "hello" | gist-push greeting.txt       # via wrapper (pipe)
  scala-cli run gist-push.scala -- --docsi readme.md < readme.md
  gist-push --docsi "readme.md" < readme.md   # also generate docsify URL

The script reads content from stdin (pipe or redirect).
Creates a private GitHub gist from stdin.
Opens the created gist in your browser automatically.
With --docsi, also prints a docsify-this.net URL (copied to clipboard).

Configuration:
  - GitHub token read from: /Users/mobe/Tokens/GITHUB-TOKEN.txt
  - docsi.py path: /Users/mobe/Projects/llm-tools/docsi.py
""".stripMargin)
  }
}
