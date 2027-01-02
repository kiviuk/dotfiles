#!/usr/bin/env -S scala-cli run --

// ./gist-search.scala -- "short"
// scala-cli run gist-search.scala -- "some-search-term"
//
//> using scala "3.6.4"
//> using dep "com.softwaremill.sttp.client4::core:4.0.8"
//> using dep "com.softwaremill.sttp.client4::circe:4.0.8"
//> using dep "io.circe::circe-core:0.14.14"
//> using dep "io.circe::circe-generic:0.14.14"

import sttp.client4.quick.*
import sttp.client4.circe.*
import sttp.client4.httpclient.HttpClientFutureBackend
import sttp.client4.httpclient.HttpClientSyncBackend
import sttp.client4.{Backend, Response, ResponseException, UriContext}
import io.circe.generic.auto.*

import scala.util.{Try, Success, Failure, Using}
import scala.io.Source
import scala.collection.mutable.ListBuffer
import java.nio.file.{Paths, Files, NoSuchFileException}
import java.net.URI
import java.awt.Desktop
import java.io.IOException
import scala.concurrent.{Future, Await, ExecutionContext}
import scala.concurrent.duration.*
import java.util.concurrent.Executors

// --- Models ---
case class GistListItem(
    id: String,
    html_url: String,
    description: Option[String]
)
case class GistFileDetail(content: Option[String])
case class GistDetail(
    id: String,
    html_url: String,
    description: Option[String],
    files: Map[String, GistFileDetail]
)
case class FoundItem(url: String, display: String)

// --- Logging Utility ---
object Log {
  def info(msg: String): Unit = println(s"[INFO] $msg")
  def warn(msg: String): Unit = Console.err.println(s"[WARN] $msg")
  def error(msg: String): Unit = Console.err.println(s"[ERROR] $msg")
}

// --- Configuration ---
object Config {
  val TokenFile = "/Users/mobe/Tokens/GITHUB-TOKEN.txt"
  val ItemsPerPage = 100
  val MaxPages = 10 // Optional safety limit
  val Parallelism = 8 // Number of parallel *async* requests allowed by context
  val PageTimeout = 45.seconds // Timeout for processing one page of details
}

// --- Token Reading ---
def readToken(): Either[String, String] = {
  val path = Paths.get(Config.TokenFile)
  if (!Files.exists(path))
    return Left(s"Missing token file: ${path.toAbsolutePath}")
  val token = Using.resource(Source.fromFile(path.toFile))(_.mkString.trim)
  if (token.isEmpty) Left("Token file is empty.") else Right(token)
}

// --- Async Gist Detail Fetcher ---
def fetchGistDetailAsync(gistId: String, headers: Map[String, String])(using
    backend: Backend[Future],
    ec: ExecutionContext
): Future[Option[GistDetail]] = {
  val url = uri"https://api.github.com/gists/$gistId"

  quickRequest
    .get(url)
    .headers(headers)
    .response(asJson[GistDetail])
    .send(backend) // Send using the async backend
    .map { response => // Process the Future result
      response.body match {
        case Right(gistDetail) => Some(gistDetail)
        case Left(err)         =>
          // Log decoding errors specifically
          err match {
            case e: ResponseException[_] => // Includes HttpError, DeserializationException
              Log.warn(
                s"Failed fetching/decoding gist $gistId: ${e.getMessage} (Status: ${response.code})"
              )
            case null => // Should be unlikely with asJson handling
              Log.warn(
                s"Unknown error processing response for gist $gistId: ${err.getMessage}"
              )
          }
          None // Indicate failure for this specific gist
      }
    }
    .recover { case e: Exception =>
      Log.warn(
        s"Network or client error fetching gist $gistId: ${e.getMessage}"
      )
      None // Indicate failure
    }
}

// --- Search in Gist ---
def searchInGist(gist: GistDetail, query: String): Seq[FoundItem] = {
  val matches = scala.collection.mutable.ListBuffer.empty[FoundItem]

  // 1. Search in gist description
  if (gist.description.exists(_.toLowerCase.contains(query.toLowerCase))) {
    matches += FoundItem(
      gist.html_url,
      s"[Gist Description] ${gist.description.getOrElse("")}"
    )
  }

  // 2. Search in file names and file content
  for {
    (filename, detail) <- gist.files.toSeq
  } {
    // Search in file name
    if (filename.toLowerCase.contains(query.toLowerCase)) {
      matches += FoundItem(
        gist.html_url,
        s"[Filename] $filename (${gist.description.getOrElse("No Desc")})"
      )
    }
    // Search in file content
    for (
      content <- detail.content
      if content.toLowerCase.contains(query.toLowerCase)
    ) {
      matches += FoundItem(
        gist.html_url,
        s"[Content] ${gist.description.getOrElse("No Desc")} ($filename)"
      )
    }
  }

  matches.toSeq
}
// --- Prompt UI ---
def promptUser(results: Seq[FoundItem]): Unit = {
  println("\n--- End of Search Results ---")
  var continue = true
  while (continue) {
    print(s"Enter number (1-${results.length}) to open URL, or 'q' to quit: ")
    scala.io.StdIn.readLine() match {
      case null | "q" | "Q" => continue = false
      case input =>
        Try(input.trim.toInt) match {
          case Success(num) if num >= 1 && num <= results.length =>
            val item = results(num - 1)
            println(s"Opening #${num}: ${item.display} - ${item.url}")
            Try(Desktop.getDesktop.browse(new URI(item.url))).failed.foreach(
              e => Log.error(s"Could not open browser: ${e.getMessage}")
            )
          case _ => println("Invalid input.")
        }
    }
  }
}

// --- Main Entry ---
@main def GistSearch(query: String*): Unit = {
  val q = query.headOption.getOrElse("")
  if (q.isEmpty || q == "--help" || q == "-h") {
    printHelp()
    return
  }

  // Create execution context for Futures
  val executor = Executors.newFixedThreadPool(Config.Parallelism)
  given ec: ExecutionContext = ExecutionContext.fromExecutor(executor)

  // Create the ASYNC backend
  given backend: Backend[Future] = HttpClientFutureBackend()

  try {
    readToken() match {
      case Left(err) =>
        Log.error(err)
        return // Exit early if token fails

      case Right(token) =>
        val headers = Map(
          "Authorization" -> s"token $token",
          "Accept" -> "application/vnd.github.v3+json"
        )
        val foundItems = ListBuffer[FoundItem]()
        var page = 1
        var keepGoing = true

        // Use a temporary sync backend just for the list fetching part
        val syncBackend = HttpClientSyncBackend()

        while (keepGoing && page <= Config.MaxPages) {
          val listUrl =
            uri"https://api.github.com/gists?page=$page&per_page=${Config.ItemsPerPage}"
          // Log.info(s"Fetching gist list page $page...")

          // --- 1. Fetch Gist List (Synchronously) ---
          val listResult = Try {
            quickRequest
              .get(listUrl)
              .headers(headers)
              .response(asJson[List[GistListItem]])
              .send(syncBackend)
          }

          listResult match {
            case Failure(e) =>
              Log.error(
                s"Fatal: Failed to fetch gist list page $page: ${e.getMessage}"
              )
              keepGoing = false // Stop if we can't get the list

            case Success(listResponse) =>
              listResponse.body match {
                case Left(err) =>
                  Log.error(
                    s"Fatal: Failed to decode gist list page $page: ${err.getMessage}"
                  )
                  Log.error(
                    s"Response body: ${listResponse.body.fold(identity, _ => "N/A")}"
                  )
                  keepGoing = false // Stop if we can't decode the list

                case Right(gists) if gists.isEmpty =>
                  // the GitHub API itself is indicating that there are no more gists available to list starting from
                  // that page number. It's the standard way pagination signals the end of results.
                  // Log.info("No more gists found.")
                  keepGoing = false

                case Right(gists) =>
                  // Log.info(s"Found ${gists.length} gists on page $page. Fetching details asynchronously...")

                  // --- 2. Fetch Details Asynchronously in Parallel ---
                  val detailFutures: List[Future[Option[GistDetail]]] =
                    gists.map { gist =>
                      fetchGistDetailAsync(
                        gist.id,
                        headers
                      ) // Pass the async backend and EC implicitly
                    }

                  // --- 3. Combine Futures ---
                  // Future.sequence converts List[Future[Option[T]]] to Future[List[Option[T]]]
                  val allDetailsFuture: Future[List[Option[GistDetail]]] =
                    Future.sequence(detailFutures)

                  // --- 4. Wait for Page Completion and Process Results ---
                  Try(
                    Await.result(allDetailsFuture, Config.PageTimeout)
                  ) match {
                    case Success(resultsWithOptions) =>
                      // resultsWithOptions is List[Option[GistDetail]]
                      val successfulDetails: List[GistDetail] =
                        resultsWithOptions.flatten // Remove None values (failures)
                      val matchesOnPage: Seq[FoundItem] =
                        successfulDetails.flatMap(gist =>
                          searchInGist(gist, q)
                        )

                      // Log.info(s"Processed page $page. Found ${matchesOnPage.length} new matches. ${gists.length - successfulDetails.length} detail fetches failed.")

                      // Display results
                      matchesOnPage.foreach { item =>
                        val currentCount =
                          foundItems.length + 1
                        println(f"$currentCount%d: ${item.display}")
                        //println(f"    URL: ${item.url}")
                        foundItems.append(
                          item
                        )
                      }

                      page += 1 // Go to next page only if this one succeeded

                    case Failure(
                          e
                        ) => // Timeout or other error during Await/Future.sequence
                      Log.error(
                        s"Failed to process details for page $page: ${e.getMessage}. Stopping search."
                      )
                      keepGoing = false
                  }
              }
          }
        }

        // Close the temporary sync backend
        syncBackend.close()

        // --- Final Output and Prompt ---
        if (foundItems.isEmpty) {
          Log.info("Search complete. No matches found.")
        } else {
          // Don't print all results again, just go to prompt
          promptUser(foundItems.toSeq)
        }
    }
  } finally {
    // Log.info("Shutting down HTTP client and thread pool...")
    backend.close()
    executor.shutdown()
    Log.info("Shutdown complete.")
  }
}

def printHelp(): Unit = {
  println("""Usage:
  scala-cli run gist-search.scala -- "<query>"
  gist-search "<query>"                    (wrapper script, if in PATH)

Search your GitHub gists by description, filename, or content.

Arguments:
  <query>     Search term (case-insensitive)

Options:
  --help, -h  Show this help message

Examples:
  scala-cli run gist-search.scala -- todo
  scala-cli run gist-search.scala -- "scala cli"
  gist-search "function"                  # via wrapper script

The script searches:
  - Gist descriptions
  - Filenames within gists
  - File contents within gists

Results are displayed with numbers. Enter a number to open the gist in your browser.

Configuration:
  - GitHub token read from: /Users/mobe/Tokens/GITHUB-TOKEN.txt
  - Max 10 pages (100 gists per page)
  - 8 parallel detail fetches
""".stripMargin)
}
