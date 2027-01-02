#!/usr/bin/env -S scala-cli run --

//> using scala "3.6.4"
//> using dep "com.softwaremill.sttp.client4::core:4.0.9"
//> using dep "com.softwaremill.sttp.client4::upickle:4.0.9"

import sttp.client4.*
import sttp.client4.httpclient.HttpClientSyncBackend
import upickle.default.write

import java.net.URI
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path, Paths, StandardCopyOption}
import java.util.regex.{Matcher, Pattern}
import scala.collection.mutable.ArrayBuffer
import scala.io.{Source, StdIn}
import scala.jdk.CollectionConverters.*
import scala.util.{Try, Using}
import scala.util.control.NonFatal

/**
 * Create or update a GitHub Gist with Markdown and one or more local images.
 *
 * Multiple images are supplied with repeated `--image FILE` options. Each
 * filename must be unique in the Gist. To place an image, put a standalone
 * `{{image:filename}}` marker in the Markdown, or repeat
 * `--replace filename=OLD_SNIPPET` with the exact existing Markdown snippet
 * or URL to replace. For an update, `--markdown` is optional: without it, the
 * script reads and preserves the Markdown from the Gist clone. If that file
 * already embeds a Gist image with the same filename, its URL is updated in
 * place; otherwise a marker is replaced or an embed is appended. A requested
 * replacement that is not found stops the update before any files are pushed.
 *
 * The image blobs and updated Markdown are committed and pushed together from
 * one temporary Gist clone. The temporary directory is removed automatically.
 * Use `--new --markdown FILE` for new content or `--update GIST_URL` for an
 * existing Gist; pass `--markdown FILE` on update only when replacing content.
 */
object GistSync {
  private val GitHubTokenFile = "/Users/mobe/Tokens/GITHUB-TOKEN.txt"
  private val GitHubApiUrl = "https://api.github.com/gists"
  private val DocsiScript = "/Users/mobe/Projects/llm-tools/docsi.py"

  private enum Mode {
    case Create
    case Update
  }

  private case class ImageInput(path: Path, replaceText: Option[String]) {
    def filename: String = path.getFileName.toString
    def marker: String = s"{{image:$filename}}"
  }

  private case class Settings(
    mode: Mode,
    gistReference: Option[String],
    markdownSource: Option[Path],
    markdownName: Option[String],
    description: String,
    isPublic: Boolean,
    images: Vector[ImageInput],
    makeDocsiLink: Boolean
  )

  private case class GistInfo(
    id: String,
    htmlUrl: String,
    gitUrl: String,
    owner: String,
    ownerId: Long,
    files: Map[String, String]
  )

  private class GistToolException(message: String) extends RuntimeException(message)

  private class TemporaryWorkspace extends AutoCloseable {
    val path: Path = Files.createTempDirectory("gist-sync-")

    override def close(): Unit = {
      if (Files.exists(path)) {
        val stream = Files.walk(path)
        val paths = ArrayBuffer.empty[Path]
        try {
          val iterator = stream.iterator()
          while (iterator.hasNext) paths += iterator.next()
        } finally {
          stream.close()
        }
        paths.reverseIterator.foreach { item =>
          try Files.deleteIfExists(item)
          catch {
            case NonFatal(error) =>
              System.err.println(s"Temporary cleanup warning for $item: ${error.getMessage}")
          }
        }
      }
    }
  }

  private case class CommandResult(exitCode: Int, output: String)

  def main(args: Array[String]): Unit = {
    try {
      if (args.contains("--help") || args.contains("-h")) {
        printHelp()
        return
      }

      val settings = if (args.isEmpty) interactiveHub() else Some(parseArgs(args))
      settings.foreach(run)
    } catch {
      case error: GistToolException =>
        System.err.println(s"Error: ${error.getMessage}")
        System.exit(1)
      case NonFatal(error) =>
        System.err.println(s"Error: ${error.getMessage}")
        System.exit(1)
    }
  }

  private def run(settings: Settings): Unit = {
    val token = readToken()
    val markdownSourceText = settings.markdownSource.map(readMarkdown)
    validateImages(settings.images)

    if (settings.mode == Mode.Create && markdownSourceText.isEmpty) {
      throw new GistToolException("Creating a Gist requires a local Markdown file (--markdown).")
    }
    if (settings.mode == Mode.Create) {
      validateReplacementInputs(settings.images, markdownSourceText.get)
    }

    val gistInfo = settings.mode match {
      case Mode.Create =>
        val markdownName = settings.markdownName
          .orElse(settings.markdownSource.map(_.getFileName.toString))
          .getOrElse(throw new GistToolException("Could not determine the new Markdown filename."))
        validateGistFilename(markdownName)
        val description = Option(settings.description.trim).filter(_.nonEmpty).getOrElse(markdownName)
        createGist(token, description, settings.isPublic, markdownName, markdownSourceText.get)
      case Mode.Update =>
        val reference = settings.gistReference.getOrElse(
          throw new GistToolException("Updating a Gist requires an ID or URL.")
        )
        val gistId = parseGistId(reference).getOrElse(
          throw new GistToolException("Could not determine a valid Gist ID from the supplied value.")
        )
        getGist(token, gistId, reference)
    }

    println()
    println("Gist Content Sync")
    println(s"  Mode: ${if (settings.mode == Mode.Create) "create new Gist" else "update existing Gist"}")
    println(s"  Gist: ${gistInfo.htmlUrl}")
    println(s"  Images: ${settings.images.size}")
    println("  Working copy: temporary directory; it will be cleaned up automatically.")

    Using.resource(new TemporaryWorkspace()) { workspace =>
      val askpass = writeAskPass(workspace.path)
      val repository = workspace.path.resolve("gist")
      runGit(
        Seq("clone", "--depth=1", gistInfo.gitUrl, repository.toString),
        None,
        askpass
      )

      configureCommitIdentity(repository, askpass, gistInfo)
      val markdownName = resolveMarkdownName(settings, gistInfo)
      validateGistFilename(markdownName)

      val originalMarkdown = markdownSourceText.getOrElse {
        val existing = repository.resolve(markdownName)
        if (!Files.isRegularFile(existing)) {
          throw new GistToolException(
            s"Markdown file '$markdownName' is not in the Gist. Supply --markdown to add new content."
          )
        }
        Files.readString(existing, UTF_8)
      }

      if (settings.images.exists(_.filename == markdownName)) {
        throw new GistToolException("An image filename cannot match the Markdown filename.")
      }
      validateReplacementInputs(settings.images, originalMarkdown)

      val imageNames = settings.images.map(_.filename)
      settings.images.foreach { image =>
        val destination = repository.resolve(image.filename)
        Files.copy(image.path, destination, StandardCopyOption.REPLACE_EXISTING)
      }

      // Gist raw URLs use the Git blob SHA, so the final Markdown and all image
      // blobs can be committed and pushed together in one revision.
      val rawUrls = settings.images.map { image =>
        val destination = repository.resolve(image.filename)
        val blobSha = runGit(
          Seq("hash-object", destination.toString),
          Some(repository),
          askpass
        ).trim
        if (!blobSha.matches("[0-9a-f]{40}")) {
          throw new GistToolException(s"Git returned an invalid image blob ID for '${image.filename}'.")
        }
        image.filename -> gistRawUrl(gistInfo, image.filename, blobSha)
      }.toMap

      val updatedMarkdown = updateImageReferences(originalMarkdown, settings.images, rawUrls)
      val markdownPath = repository.resolve(markdownName)
      Files.writeString(markdownPath, updatedMarkdown, UTF_8)
      val changed = commitAndPush(
        repository,
        askpass,
        (imageNames :+ markdownName).distinct,
        "Update Gist Markdown and add images"
      )

      println()
      println("Gist update complete.")
      println(s"  Gist URL: ${gistInfo.htmlUrl}")
      println(s"  Markdown file: $markdownName")
      rawUrls.foreach { case (name, url) => println(s"  Image $name: $url") }
      if (changed && settings.images.nonEmpty) println("  Markdown and images were pushed together in one commit.")
      else if (changed) println("  Markdown was pushed in one commit.")
      else println("  No changes needed; the Gist is already up to date.")
      if (settings.makeDocsiLink) printDocsiLink(gistInfo.htmlUrl, markdownName)
    }
  }

  private def createGist(
    token: String,
    description: String,
    isPublic: Boolean,
    markdownName: String,
    markdown: String
  ): GistInfo = {
    val body = ujson.Obj(
      "description" -> ujson.Str(description),
      "public" -> ujson.Bool(isPublic),
      "files" -> ujson.Obj(markdownName -> ujson.Obj("content" -> ujson.Str(markdown)))
    )

    val backend = HttpClientSyncBackend()
    try {
      val response = basicRequest
        .post(uri"$GitHubApiUrl")
        .header("Authorization", s"Bearer $token")
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28")
        .header("Content-Type", "application/json")
        .body(write(body))
        .response(asStringAlways)
        .send(backend)

      if (response.code.code < 200 || response.code.code >= 300) {
        throw new GistToolException(
          s"GitHub could not create the Gist (HTTP ${response.code.code}). ${response.body}"
        )
      }
      parseGistInfo(ujson.read(response.body), "")
    } finally backend.close()
  }

  private def getGist(token: String, gistId: String, originalReference: String): GistInfo = {
    val backend = HttpClientSyncBackend()
    try {
      val response = basicRequest
        .get(uri"$GitHubApiUrl/$gistId")
        .header("Authorization", s"Bearer $token")
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28")
        .header("Cache-Control", "no-cache")
        .response(asStringAlways)
        .send(backend)

      if (response.code.code < 200 || response.code.code >= 300) {
        throw new GistToolException(
          s"GitHub could not read Gist '$originalReference' (HTTP ${response.code.code}). ${response.body}"
        )
      }
      parseGistInfo(ujson.read(response.body), originalReference)
    } finally backend.close()
  }

  private def parseGistInfo(value: ujson.Value, reference: String): GistInfo = {
    val id = value("id").str
    val htmlUrl = Try(value("html_url").str).getOrElse(s"https://gist.github.com/$id")
    val gitUrl = Try(value("git_push_url").str)
      .orElse(Try(value("git_pull_url").str))
      .getOrElse(s"https://gist.github.com/$id.git")
    val ownerValue = value.obj.get("owner").filter(_ != ujson.Null)
    val owner = ownerValue.flatMap(obj => obj.obj.get("login").map(_.str)).getOrElse {
      parseOwner(reference).getOrElse(
        throw new GistToolException("GitHub did not return the Gist owner, and it could not be read from the URL.")
      )
    }
    val ownerId = ownerValue.flatMap(obj => obj.obj.get("id").map(_.num.toLong)).getOrElse(0L)
    val files = value("files").obj.iterator.flatMap { case (name, file) =>
      file.obj.get("raw_url").map(raw => name -> raw.str)
    }.toMap
    GistInfo(id, htmlUrl, gitUrl, owner, ownerId, files)
  }

  private def gistRawUrl(gist: GistInfo, filename: String, blobSha: String): String = {
    s"https://gist.githubusercontent.com/${gist.owner}/${gist.id}/raw/$blobSha/${encodePathSegment(filename)}"
  }

  private def encodePathSegment(value: String): String = {
    val output = new StringBuilder
    val hex = "0123456789ABCDEF"
    value.getBytes(UTF_8).foreach { rawByte =>
      val byte = rawByte & 0xff
      val unreserved =
        (byte >= 'A' && byte <= 'Z') ||
          (byte >= 'a' && byte <= 'z') ||
          (byte >= '0' && byte <= '9') ||
          byte == '-' || byte == '_' || byte == '.' || byte == '~'
      if (unreserved) output.append(byte.toChar)
      else {
        output.append('%')
        output.append(hex.charAt(byte >>> 4))
        output.append(hex.charAt(byte & 0x0f))
      }
    }
    output.toString
  }

  private def resolveMarkdownName(settings: Settings, gist: GistInfo): String = {
    settings.markdownName
      .orElse {
        settings.markdownSource.map(_.getFileName.toString).filter(gist.files.contains)
      }
      .orElse {
        val markdownFiles = gist.files.keys.filter(name => isMarkdown(name)).toVector.sorted
        if (markdownFiles.size == 1) Some(markdownFiles.head)
        else if (markdownFiles.isEmpty && settings.markdownSource.nonEmpty) {
          settings.markdownSource.map(_.getFileName.toString)
        } else if (markdownFiles.size > 1) {
          chooseMarkdownFile(markdownFiles)
        } else None
      }
      .getOrElse {
        throw new GistToolException(
          s"Could not choose a Markdown file in ${gist.htmlUrl}. Supply --markdown-name."
        )
      }
  }

  private def chooseMarkdownFile(files: Vector[String]): Option[String] = {
    if (System.console() == null) None
    else {
      println("Markdown files in this Gist:")
      files.zipWithIndex.foreach { case (file, index) => println(s"  ${index + 1}) $file") }
      val answer = prompt("Choose a number")
      Try(answer.toInt).toOption.filter(i => i >= 1 && i <= files.size).map(i => files(i - 1))
    }
  }

  private def validateImages(images: Vector[ImageInput]): Unit = {
    val duplicateNames = images.groupBy(_.filename).collect { case (name, copies) if copies.size > 1 => name }
    if (duplicateNames.nonEmpty) {
      throw new GistToolException(s"Image filenames must be unique: ${duplicateNames.mkString(", ")}")
    }
    images.foreach { image =>
      if (!Files.isRegularFile(image.path)) {
        throw new GistToolException(s"Image file does not exist: ${image.path}")
      }
      validateGistFilename(image.filename)
    }
  }

  private def validateReplacementInputs(images: Vector[ImageInput], markdown: String): Unit = {
    images.foreach { image =>
      image.replaceText.foreach { snippet =>
        if (!markdown.contains(snippet)) {
          throw new GistToolException(
            s"Replacement snippet for '${image.filename}' was not found in the Markdown. No changes were pushed."
          )
        }
      }
    }
  }

  private def updateImageReferences(
    markdown: String,
    images: Vector[ImageInput],
    rawUrls: Map[String, String]
  ): String = {
    images.foldLeft(markdown) { (current, image) =>
      val rawUrl = rawUrls(image.filename)
      val altText = image.filename.stripSuffix(extensionOf(image.filename)).replace('-', ' ').replace('_', ' ')
      val imageMarkdown = s"![$altText]($rawUrl)"
      val reference = image.replaceText.getOrElse(image.marker)

      if (current.contains(reference)) {
        replaceImageReference(current, reference, imageMarkdown)
      } else if (image.replaceText.nonEmpty) {
        throw new GistToolException(s"Replacement text for '${image.filename}' disappeared before update.")
      } else if (current.contains(rawUrl)) {
        current
      } else {
        val replacedExisting = replaceExistingGistImage(current, rawUrl, imageMarkdown)
        if (replacedExisting != current) replacedExisting
        else s"${current.stripTrailing()}\n\n$imageMarkdown\n"
      }
    }
  }

  private def replaceExistingGistImage(markdown: String, newRawUrl: String, replacement: String): String = {
    val rawMarker = "/raw/"
    val markerIndex = newRawUrl.indexOf(rawMarker)
    if (markerIndex < 0) return markdown

    val prefix = newRawUrl.substring(0, markerIndex + rawMarker.length)
    val remainder = newRawUrl.substring(markerIndex + rawMarker.length)
    val separator = remainder.indexOf('/')
    if (separator <= 0 || separator == remainder.length - 1) return markdown

    val encodedFilename = remainder.substring(separator + 1)
    val oldUrlPattern = Pattern.compile(
      Pattern.quote(prefix) + "[0-9a-fA-F]{40}/" + Pattern.quote(encodedFilename)
    )
    val matcher = oldUrlPattern.matcher(markdown)
    val oldUrls = ArrayBuffer.empty[String]
    while (matcher.find()) {
      if (!oldUrls.contains(matcher.group())) oldUrls += matcher.group()
    }

    oldUrls.foldLeft(markdown) { (current, oldUrl) =>
      replaceMarkdownLinkUrl(current, oldUrl, replacement)
    }
  }

  private def replaceImageReference(markdown: String, reference: String, replacement: String): String = {
    val linked = replaceMarkdownLinkUrl(markdown, reference, replacement)
    if (linked != markdown) linked else markdown.replace(reference, replacement)
  }

  private def replaceMarkdownLinkUrl(markdown: String, reference: String, replacement: String): String = {
    val urlPattern = Pattern.compile(
      "!?\\[[^\\]\\n]*\\]\\(\\s*<?" + Pattern.quote(reference) + ">?\\s*\\)"
    )
    val matcher = urlPattern.matcher(markdown)
    if (matcher.find()) matcher.reset().replaceAll(Matcher.quoteReplacement(replacement))
    else markdown
  }

  private def commitAndPush(
    repository: Path,
    askpass: Path,
    filenames: Seq[String],
    message: String
  ): Boolean = {
    if (filenames.isEmpty) return false

    runGit(Seq("add", "--") ++ filenames, Some(repository), askpass)
    val status = runGit(Seq("status", "--porcelain", "--untracked-files=all"), Some(repository), askpass)
    if (status.trim.isEmpty) return false

    runGit(Seq("commit", "-m", message), Some(repository), askpass)
    val branch = runGit(Seq("branch", "--show-current"), Some(repository), askpass).trim
    val targetBranch = if (branch.nonEmpty) branch else "main"
    runGit(Seq("push", "origin", s"HEAD:$targetBranch"), Some(repository), askpass)
    true
  }

  private def runGit(args: Seq[String], directory: Option[Path], askpass: Path): String = {
    val command = Seq("git", "-c", "credential.helper=") ++ args
    val processBuilder = new ProcessBuilder(command.asJava).redirectErrorStream(true)
    directory.foreach(path => processBuilder.directory(path.toFile))
    val environment = processBuilder.environment()
    environment.put("GIT_ASKPASS", askpass.toAbsolutePath.toString)
    environment.put("GIT_TERMINAL_PROMPT", "0")
    environment.put("GCM_INTERACTIVE", "Never")

    val process = processBuilder.start()
    val output = Using.resource(Source.fromInputStream(process.getInputStream, "UTF-8"))(_.mkString)
    val exitCode = process.waitFor()
    if (exitCode != 0) {
      val detail = output.trim
      throw new GistToolException(
        s"Git command failed (${args.headOption.getOrElse("git")}, exit $exitCode).${if (detail.nonEmpty) s"\n$detail" else ""}"
      )
    }
    output
  }

  private def writeAskPass(directory: Path): Path = {
    val path = directory.resolve("git-askpass.sh")
    val script =
      """#!/bin/sh
        |case "$1" in
        |  *Username*) printf '%s\n' 'x-access-token' ;;
        |  *Password*) cat /Users/mobe/Tokens/GITHUB-TOKEN.txt ;;
        |  *) exit 1 ;;
        |esac
        |""".stripMargin
    Files.writeString(path, script, UTF_8)
    if (!path.toFile.setExecutable(true, true)) {
      throw new GistToolException("Could not make the temporary Git credential helper executable.")
    }
    path
  }

  private def configureCommitIdentity(repository: Path, askpass: Path, gist: GistInfo): Unit = {
    val name = gist.owner
    val email = if (gist.ownerId > 0) s"${gist.ownerId}+${gist.owner}@users.noreply.github.com"
                else s"${gist.owner}@users.noreply.github.com"
    runGit(Seq("config", "user.name", name), Some(repository), askpass)
    runGit(Seq("config", "user.email", email), Some(repository), askpass)
  }

  private def readToken(): String = {
    val token = Try(Using.resource(Source.fromFile(GitHubTokenFile, "UTF-8"))(_.mkString.trim))
      .getOrElse(throw new GistToolException(s"Could not read GitHub token from $GitHubTokenFile"))
    if (token.isEmpty) throw new GistToolException(s"$GitHubTokenFile is empty.")
    token
  }

  private def readMarkdown(path: Path): String = {
    if (!Files.isRegularFile(path)) throw new GistToolException(s"Markdown file does not exist: $path")
    Files.readString(path, UTF_8)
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

  private def parseOwner(value: String): Option[String] = {
    Try(new URI(value)).toOption.filter(uri => Option(uri.getHost).exists(_.equalsIgnoreCase("gist.github.com")))
      .flatMap(uri => Option(uri.getPath).toSeq.flatMap(_.split("/").filter(_.nonEmpty)).headOption)
  }

  private def validateGistFilename(filename: String): Unit = {
    if (filename.trim.isEmpty || Paths.get(filename).getFileName.toString != filename || filename.contains("/")) {
      throw new GistToolException(s"Gist filenames must be plain filenames, not paths: '$filename'")
    }
  }

  private def isMarkdown(filename: String): Boolean = {
    val lower = filename.toLowerCase
    lower.endsWith(".md") || lower.endsWith(".markdown")
  }

  private def extensionOf(filename: String): String = {
    val dot = filename.lastIndexOf('.')
    if (dot >= 0) filename.substring(dot) else ""
  }

  private def printDocsiLink(gistUrl: String, markdownName: String): Unit = {
    val selectedGist = s"$gistUrl#file-${slugify(markdownName)}"
    Try {
      val process = new ProcessBuilder(DocsiScript, selectedGist)
        .redirectErrorStream(true)
        .start()
      val output = Using.resource(Source.fromInputStream(process.getInputStream, "UTF-8"))(_.mkString.trim)
      val exitCode = process.waitFor()
      if (exitCode == 0 && output.nonEmpty) println(s"  Docsify URL: $output")
      else println("  Docsify link could not be generated; use the Gist URL above.")
    }.recover {
      case NonFatal(error) =>
        println(s"  Docsify link could not be generated: ${error.getMessage}")
    }
  }

  private def slugify(filename: String): String = {
    filename.toLowerCase.replaceAll("[^a-z0-9]+", "-").stripPrefix("-").stripSuffix("-")
  }

  private def prompt(message: String): String = {
    print(s"$message: ")
    Option(StdIn.readLine()).getOrElse("").trim
  }

  private def promptPath(message: String, optional: Boolean): Option[Path] = {
    val answer = prompt(message)
    if (answer.isEmpty && optional) None
    else if (answer.isEmpty) throw new GistToolException(s"$message is required.")
    else Some(expandHome(answer))
  }

  private def expandHome(value: String): Path = {
    if (value == "~") Paths.get(System.getProperty("user.home"))
    else if (value.startsWith("~/")) Paths.get(System.getProperty("user.home"), value.drop(2))
    else Paths.get(value)
  }

  private def askYesNo(message: String, defaultYes: Boolean): Boolean = {
    val suffix = if (defaultYes) " [Y/n]" else " [y/N]"
    prompt(message + suffix).toLowerCase match {
      case "y" | "yes" => true
      case "n" | "no" => false
      case "" => defaultYes
      case _ => defaultYes
    }
  }

  private def interactiveHub(): Option[Settings] = {
    println("╔══════════════════════════════════════════════╗")
    println("║              Gist Content Sync               ║")
    println("╚══════════════════════════════════════════════╝")
    println("  1) Create a new Gist from a Markdown file")
    println("  2) Update an existing Gist")
    println("  q) Quit")

    val mode = prompt("Choose an option").toLowerCase match {
      case "1" => Mode.Create
      case "2" => Mode.Update
      case "q" | "quit" => return None
      case _ => throw new GistToolException("Choose 1, 2, or q.")
    }

    val gistReference = if (mode == Mode.Update) {
      Some(prompt("Existing Gist URL or ID"))
    } else None

    val markdownPath = if (mode == Mode.Create) {
      promptPath("Markdown file to publish", optional = false)
    } else {
      promptPath("Replacement Markdown file (blank keeps the Gist's current content)", optional = true)
    }

    val markdownName = prompt("Gist Markdown filename (blank uses the file's current/default name)") match {
      case "" => None
      case name => Some(name)
    }

    val description = if (mode == Mode.Create) prompt("Gist description (blank uses the Markdown filename)") else ""
    val isPublic = mode == Mode.Create && askYesNo("Make this Gist public?", defaultYes = false)

    val images = ArrayBuffer.empty[ImageInput]
    var done = false
    while (!done) {
      val answer = prompt("Image file path (blank when finished)")
      if (answer.isEmpty) done = true
      else {
        val path = expandHome(answer)
        if (!Files.isRegularFile(path)) throw new GistToolException(s"Image file does not exist: $path")
        val replacement = prompt(
          s"Exact Markdown snippet/URL to replace for '${path.getFileName}' (blank uses marker or appends image)"
        )
        images += ImageInput(path, Option(replacement).filter(_.nonEmpty))
      }
    }

    val makeDocsiLink = askYesNo("Generate a Docsify link after the update?", defaultYes = true)
    Some(Settings(
      mode,
      gistReference,
      markdownPath,
      markdownName,
      description,
      isPublic,
      images.toVector,
      makeDocsiLink
    ))
  }

  private def parseArgs(args: Array[String]): Settings = {
    var mode: Option[Mode] = None
    var gistReference: Option[String] = None
    var markdownSource: Option[Path] = None
    var markdownName: Option[String] = None
    var description = ""
    var isPublic = false
    var makeDocsiLink = false
    val imagePaths = ArrayBuffer.empty[Path]
    val replacements = ArrayBuffer.empty[(String, String)]
    var index = 0

    def nextValue(option: String): String = {
      if (index + 1 >= args.length) throw new GistToolException(s"$option requires a value.")
      index += 1
      args(index)
    }

    while (index < args.length) {
      args(index) match {
        case "--new" =>
          if (mode.nonEmpty) throw new GistToolException("Choose only one of --new or --update.")
          mode = Some(Mode.Create)
        case "--update" =>
          if (mode.nonEmpty) throw new GistToolException("Choose only one of --new or --update.")
          mode = Some(Mode.Update)
          gistReference = Some(nextValue("--update"))
        case "--markdown" => markdownSource = Some(expandHome(nextValue("--markdown")))
        case "--markdown-name" => markdownName = Some(nextValue("--markdown-name"))
        case "--description" => description = nextValue("--description")
        case "--public" => isPublic = true
        case "--private" => isPublic = false
        case "--image" => imagePaths += expandHome(nextValue("--image"))
        case "--replace" =>
          val value = nextValue("--replace")
          val split = value.indexOf('=')
          if (split <= 0 || split == value.length - 1) {
            throw new GistToolException("--replace format is IMAGE_FILENAME=EXACT_MARKDOWN_SNIPPET")
          }
          replacements += value.substring(0, split) -> value.substring(split + 1)
        case "--docsi" => makeDocsiLink = true
        case unknown => throw new GistToolException(s"Unknown option: $unknown")
      }
      index += 1
    }

    val selectedMode = mode.getOrElse(
      throw new GistToolException("Choose --new or --update <Gist URL or ID>.")
    )
    if (selectedMode == Mode.Create && markdownSource.isEmpty) {
      throw new GistToolException("--new requires --markdown <file>.")
    }
    if (selectedMode == Mode.Update && gistReference.isEmpty) {
      throw new GistToolException("--update requires a Gist URL or ID.")
    }

    val replacementMap = replacements.toMap
    val images = imagePaths.toVector.map { path =>
      val name = path.getFileName.toString
      ImageInput(path, replacementMap.get(name))
    }
    val unmatched = replacementMap.keySet -- images.map(_.filename).toSet
    if (unmatched.nonEmpty) {
      throw new GistToolException(s"--replace names no supplied image: ${unmatched.mkString(", ")}")
    }

    Settings(
      selectedMode,
      gistReference,
      markdownSource,
      markdownName,
      description,
      isPublic,
      images,
      makeDocsiLink
    )
  }

  private def printHelp(): Unit = {
    println("""Usage:
  scala-cli run gist-sync.scala --               # open the interactive hub
  scala-cli run gist-sync.scala -- --new --markdown FILE [options]
  scala-cli run gist-sync.scala -- --update GIST_URL [options]

Create or update a Gist with Markdown and image files. Image files are added
through the Gist Git endpoint. The script calculates each image's Git blob ID,
uses it to build the raw image URL, then commits the Markdown and image files
together in one push from the same temporary working copy.

Options:
  --new                         Create a new private Gist (default visibility)
  --update URL_OR_ID            Update an existing Gist
  --markdown FILE               Markdown source to publish/replace. For updates,
                                omit this to read and preserve the Gist's current
                                Markdown; local copies are not required.
  --markdown-name NAME          Target Markdown filename; an update with one
                                Markdown file selects it automatically
  --description TEXT            Description for a new Gist
  --public                      Create a public Gist (default is private)
  --private                     Create a private Gist
  --image FILE                  Add or replace an image; repeat for multiple
                                images. Each image basename must be unique. For
                                updates without --markdown, an existing Gist
                                image link with this filename is updated in place.
  --replace IMAGE=SNIPPET        Replace an exact Markdown snippet or URL with
                                that image's embed; repeat once per image as
                                needed. IMAGE is the local file's basename.
                                Without --replace, {{image:filename}} is
                                replaced automatically; if absent, an embed is
                                appended. A missing requested snippet stops the
                                update before any files are pushed.
  --docsi                       Also print a Docsify link after the update
  --help, -h                    Show this help

Examples:
  # Put one standalone marker per image in notes.md
  scala-cli run gist-sync.scala -- --new --markdown notes.md \
    --image diagram.png --image chart.png

  scala-cli run gist-sync.scala -- --new --markdown notes.md --image diagram.png \
    --replace diagram.png="{{image:diagram.png}}" --docsi
  # Keep the existing Markdown; update the same-named Gist image in place
  scala-cli run gist-sync.scala -- --update https://gist.github.com/user/id --image diagram.png

  # Supply local Markdown only when replacing its content
  scala-cli run gist-sync.scala -- --update https://gist.github.com/user/id \
    --markdown updated-notes.md --markdown-name notes.md --image diagram.png

Configuration:
  GitHub token: /Users/mobe/Tokens/GITHUB-TOKEN.txt
  The token must have Gists: write permission.
  Git must be installed and able to push to GitHub over HTTPS.
""")
  }
}
