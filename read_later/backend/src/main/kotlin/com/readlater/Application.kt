package com.readlater

import io.ktor.serialization.kotlinx.json.*
import io.ktor.server.application.*
import io.ktor.server.engine.*
import io.ktor.server.netty.*
import io.ktor.server.plugins.callloging.*
import io.ktor.server.plugins.contentnegotiation.*
import io.ktor.server.plugins.cors.routing.*
import io.ktor.server.plugins.statuspages.*
import io.ktor.server.request.*
import io.ktor.server.response.*
import io.ktor.server.routing.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.slf4j.LoggerFactory
import org.slf4j.event.Level
import java.net.URI
import java.net.URISyntaxException

private val logger = LoggerFactory.getLogger("ReadLaterServer")

// -----------------------------------------------------------------------------
// DATA MODELS
// -----------------------------------------------------------------------------

@Serializable
data class SummarizeRequest(val url: String)

@Serializable
data class ArticleSummary(
    val title: String,
    val url: String,
    val summary: String,
    val scrapedSuccessfully: Boolean
)

@Serializable
data class ErrorResponse(val error: String)

fun main() {
    embeddedServer(Netty, port = 8081, host = "0.0.0.0", module = Application::module)
        .start(wait = true)
}

fun Application.module() {
    install(CallLogging) {
        level = Level.INFO
    }

    install(ContentNegotiation) {
        json(kotlinx.serialization.json.Json {
            prettyPrint = true
            ignoreUnknownKeys = true
        })
    }

    install(CORS) {
        anyHost() // local-dev only: fine because nothing here is deployed publicly
        allowHeader(io.ktor.http.HttpHeaders.ContentType)
        allowMethod(io.ktor.http.HttpMethod.Post)
        allowMethod(io.ktor.http.HttpMethod.Get)
    }

    install(StatusPages) {
        exception<Throwable> { call, cause ->
            logger.error("Unhandled exception on ${call.request.uri}", cause)
            call.respond(
                io.ktor.http.HttpStatusCode.InternalServerError,
                ErrorResponse(error = cause.message ?: "Unknown server error")
            )
        }
    }

    val summarizer = SummarizerService()

    routing {
        get("/") {
            call.respondText("Read-Later backend running. POST JSON {\"url\": \"...\"} to /summarize")
        }

        get("/health") {
            call.respondText("OK")
        }

        post("/summarize") {
            val request = call.receive<SummarizeRequest>()
            val trimmedUrl = request.url.trim()

            // Validate BEFORE doing any network I/O. This turns "garbage in"
            // into a clean, fast 400 response instead of a confusing 500
            // several seconds later once Jsoup gives up trying to connect.
            val validationError = validateUrl(trimmedUrl)
            if (validationError != null) {
                call.respond(io.ktor.http.HttpStatusCode.BadRequest, ErrorResponse(error = validationError))
                return@post
            }

            val summary = withContext(Dispatchers.IO) {
                summarizer.summarizeUrl(trimmedUrl)
            }

            call.respond(summary)
        }
    }
}

// Validates that a submitted URL is well-formed and uses http/https before
// we ever hand it to Jsoup. Returns a human-readable error message, or null
// if the URL is acceptable.
private fun validateUrl(url: String): String? {
    if (url.isBlank()) return "url must not be blank"
    if (url.length > 2048) return "url is too long"

    val parsed = try {
        URI(url)
    } catch (e: URISyntaxException) {
        return "url is not a valid URI"
    }

    val scheme = parsed.scheme?.lowercase()
    if (scheme != "http" && scheme != "https") {
        return "url must start with http:// or https://"
    }
    if (parsed.host.isNullOrBlank()) {
        return "url must include a host (e.g. https://example.com/article)"
    }
    return null
}

// -----------------------------------------------------------------------------
// SUMMARIZER SERVICE
// -----------------------------------------------------------------------------
class SummarizerService {

    fun summarizeUrl(url: String): ArticleSummary {
        return runCatching {
            val doc: Document = Jsoup.connect(url)
                .userAgent("Mozilla/5.0 (compatible; ReadLaterBot/1.0)")
                .timeout(8000) // milliseconds
                // Cap the response body Jsoup will read (2 MB). Without this,
                // a huge or misbehaving page could tie up an IO thread and a
                // large chunk of memory for an unbounded amount of time.
                .maxBodySize(2 * 1024 * 1024)
                .get()

            val title = extractTitle(doc)

            // Prefer <p> tags nested inside an <article> element (semantic
            // HTML); fall back to ALL <p> tags on the page if no <article>
            // is present, which covers most blog/news layouts.
            val paragraphElements = doc.select("article p").ifEmpty { doc.select("p") }

            val bodyText = paragraphElements
                .joinToString(" ") { it.text() }
                .trim()

            if (bodyText.isBlank()) {
                error("No paragraph text found")
            }

            val summary = heuristicSummary(bodyText, maxSentences = 5)

            ArticleSummary(
                title = title,
                url = url,
                summary = summary,
                scrapedSuccessfully = true
            )
        }.getOrElse { throwable ->
            logger.warn("Scrape failed for $url: ${throwable.message}")
            // Fallback: scraping failed (network error, blocked, no content,
            // timeout). We still return a well-formed, useful response
            // instead of a 500, so the Flutter UI always has something
            // sensible to display.
            ArticleSummary(
                title = deriveTitleFromUrl(url),
                url = url,
                summary = "Could not automatically extract this article's content " +
                        "(reason: ${throwable.message}). This is a placeholder " +
                        "summary — you can still revisit the original link.",
                scrapedSuccessfully = false
            )
        }
    }

    // Prefers the Open Graph title (og:title), which news/blog sites set
    // deliberately for link previews and is usually cleaner than the raw
    // <title> tag (which often has " | Site Name" suffixes etc). Falls back
    // to <title>, then a generic placeholder.
    private fun extractTitle(doc: Document): String {
        val ogTitle = doc.select("meta[property=og:title]").firstOrNull()?.attr("content")
        if (!ogTitle.isNullOrBlank()) return ogTitle.trim()

        val docTitle = doc.title()
        if (docTitle.isNotBlank()) return docTitle.trim()

        return "Untitled Article"
    }

    // A lightweight extractive summarization heuristic: split the body text
    // into sentences using punctuation boundaries, then take the first N.
    private fun heuristicSummary(text: String, maxSentences: Int): String {
        val sentences = text.split(Regex("(?<=[.!?])\\s+"))
            .map { it.trim() }
            .filter { it.length > 20 } // discard short fragments/noise (e.g. nav labels)

        return if (sentences.isEmpty()) {
            text.take(400) // last-resort: just truncate raw text
        } else {
            sentences.take(maxSentences).joinToString(" ")
        }
    }

    private fun deriveTitleFromUrl(url: String): String {
        return runCatching {
            val host = URI(url).host ?: url
            host.removePrefix("www.")
        }.getOrDefault(url)
    }
}
