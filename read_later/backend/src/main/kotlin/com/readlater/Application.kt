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
import org.slf4j.event.Level

// -----------------------------------------------------------------------------
// DATA MODELS
// -----------------------------------------------------------------------------

// Incoming request body: { "url": "https://example.com/article" }
@Serializable
data class SummarizeRequest(val url: String)

// Outgoing response body sent back to Flutter.
@Serializable
data class ArticleSummary(
    val title: String,
    val url: String,
    val summary: String,
    // "success" tells the client whether we scraped real content or
    // fell back to a mocked summary (e.g., site blocked scraping).
    val scrapedSuccessfully: Boolean
)

// A simple error payload for StatusPages to return on failure.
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
        anyHost()
        allowHeader(io.ktor.http.HttpHeaders.ContentType)
        allowMethod(io.ktor.http.HttpMethod.Post)
        allowMethod(io.ktor.http.HttpMethod.Get)
    }

    install(StatusPages) {
        exception<Throwable> { call, cause ->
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

        // ---------------------------------------------------------------
        // POST /summarize
        // ---------------------------------------------------------------
        post("/summarize") {
            // call.receive<T>() uses the installed ContentNegotiation plugin
            // to deserialize the request body into our SummarizeRequest type.
            // This is a suspend function — it doesn't block a thread while
            // reading the request body off the network.
            val request = call.receive<SummarizeRequest>()

            if (request.url.isBlank()) {
                call.respond(
                    io.ktor.http.HttpStatusCode.BadRequest,
                    ErrorResponse(error = "url must not be blank")
                )
                return@post // early return from the route handler lambda
            }

            // Jsoup's network call is BLOCKING I/O. We must not run blocking
            // code directly on Ktor's event-loop dispatcher, or we'd stall
            // other requests. withContext(Dispatchers.IO) moves this work to
            // a thread pool designed for blocking calls, then suspends until
            // it completes — the coroutine equivalent of Dart's
            // `await compute(...)` for offloading blocking work.
            val summary = withContext(Dispatchers.IO) {
                summarizer.summarizeUrl(request.url)
            }

            call.respond(summary)
        }
    }
}

// -----------------------------------------------------------------------------
// SUMMARIZER SERVICE
// -----------------------------------------------------------------------------
class SummarizerService {

    // Extracts and summarizes text from an article URL. Guaranteed to
    // return SOME summary (real or mocked) so the backend "runs entirely
    // out-of-the-box" even for pages that block scraping.
    fun summarizeUrl(url: String): ArticleSummary {
        return runCatching {
            val doc: Document = Jsoup.connect(url)
                .userAgent("Mozilla/5.0 (compatible; ReadLaterBot/1.0)")
                .timeout(8000) // milliseconds
                .get()

            val title = doc.title().ifBlank { "Untitled Article" }

            // Prefer <p> tags nested inside an <article> element (semantic
            // HTML); fall back to ALL <p> tags on the page if no <article>
            // is present, which covers most blog/news layouts.
            val paragraphElements = doc.select("article p").ifEmpty { doc.select("p") }

            val bodyText = paragraphElements
                .joinToString(" ") { it.text() }
                .trim()

            if (bodyText.isBlank()) {
                // No usable text found — treat as a scrape failure and fall
                // through to the mocked branch below via an exception.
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
            // Fallback: scraping failed (network error, blocked, no content).
            // We still return a well-formed, useful response instead of a 500,
            // so the Flutter UI always has something sensible to display.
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

    // A lightweight extractive summarization heuristic: split the body text
    // into sentences using punctuation boundaries, then take the first N.
    // This avoids needing an external ML/AI summarization API so the demo
    // works entirely offline/self-contained.
    private fun heuristicSummary(text: String, maxSentences: Int): String {
        // Regex splits on '.', '!', or '?' followed by whitespace — a naive
        // but effective sentence boundary detector for well-formed prose.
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
            val host = java.net.URI(url).host ?: url
            host.removePrefix("www.")
        }.getOrDefault(url)
    }
}
