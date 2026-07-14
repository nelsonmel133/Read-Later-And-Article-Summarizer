import 'dart:async'; // for TimeoutException
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const ReadLaterApp());
}

class ReadLaterApp extends StatelessWidget {
  const ReadLaterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Read Later',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const ArticleListScreen(),
    );
  }
}

// -----------------------------------------------------------------------------
// DATA MODEL
// -----------------------------------------------------------------------------
class Article {
  final String title;
  final String url;
  final String summary;
  final bool scrapedSuccessfully;

  Article({
    required this.title,
    required this.url,
    required this.summary,
    required this.scrapedSuccessfully,
  });

  factory Article.fromJson(Map<String, dynamic> json) {
    return Article(
      title: json['title'] as String,
      url: json['url'] as String,
      summary: json['summary'] as String,
      scrapedSuccessfully: json['scrapedSuccessfully'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'url': url,
        'summary': summary,
        'scrapedSuccessfully': scrapedSuccessfully,
      };
}

// -----------------------------------------------------------------------------
// STATE MANAGEMENT — ChangeNotifier, backed by local persistence
// -----------------------------------------------------------------------------
class ArticleStore extends ChangeNotifier {
  // Use 10.0.2.2 for Android emulator, or your machine's LAN IP for a
  // physical device. For iOS simulator / desktop, 'localhost' works fine.
  static const String _baseUrl = 'http://10.0.2.2:8081';
  static const String _storageKey = 'saved_articles_v1';
  static const Duration _requestTimeout = Duration(seconds: 12);

  final List<Article> articles = [];
  bool isLoading = false;
  bool isRestoring = true; // true while loading persisted articles on launch
  String? errorMessage;

  ArticleStore() {
    _restore();
  }

  // Loads previously-saved articles from local storage on app startup, so
  // the list isn't empty every time the app is relaunched. SharedPreferences
  // is a thin wrapper over platform-native key-value storage (NSUserDefaults
  // on iOS, SharedPreferences on Android) — fine for a modest JSON blob like
  // this list; a real production app with a large dataset would reach for
  // sqflite/drift instead.
  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null) {
        final List<dynamic> decoded = jsonDecode(raw);
        articles.addAll(decoded.map((e) => Article.fromJson(e as Map<String, dynamic>)));
      }
    } catch (_) {
      // If stored data is ever corrupt (e.g. from a future schema change),
      // fail open with an empty list rather than crashing app startup.
    } finally {
      isRestoring = false;
      notifyListeners();
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(articles.map((a) => a.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  // Validates the URL client-side before ever hitting the network — catches
  // typos and obviously-malformed input immediately instead of waiting on a
  // round trip just to get a 400 back.
  String? _validateUrl(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return 'Please enter a URL.';

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      return 'Enter a full URL, e.g. https://example.com/article';
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return 'URL must start with http:// or https://';
    }
    return null; // valid
  }

  Future<void> submitUrl(String url) async {
    final validationError = _validateUrl(url);
    if (validationError != null) {
      errorMessage = validationError;
      notifyListeners();
      return;
    }

    isLoading = true;
    errorMessage = null;
    notifyListeners();

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/summarize'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'url': url.trim()}),
          )
          // .timeout() races the request against a duration; if the server
          // never responds (hung connection, backend not running, etc.) we
          // fail cleanly instead of leaving the spinner stuck forever.
          .timeout(_requestTimeout);

      if (response.statusCode == 200) {
        final Map<String, dynamic> decoded = jsonDecode(response.body);
        final article = Article.fromJson(decoded);
        articles.insert(0, article);
        await _persist();
      } else {
        // The backend returns {"error": "..."} on 4xx/5xx — surface that
        // message directly when present, since it's usually more specific
        // than a bare status code (e.g. "url must include a host").
        String message = 'Server returned ${response.statusCode}';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map && decoded['error'] is String) {
            message = decoded['error'] as String;
          }
        } catch (_) {
          // response body wasn't JSON — keep the generic message
        }
        errorMessage = message;
      }
    } on TimeoutException {
      errorMessage = 'The server took too long to respond. Is it running?';
    } catch (e) {
      errorMessage = 'Failed to reach server: $e';
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> removeArticle(Article article) async {
    articles.remove(article);
    notifyListeners();
    await _persist();
  }

  void dismissError() {
    errorMessage = null;
    notifyListeners();
  }
}

// -----------------------------------------------------------------------------
// UI SCREEN
// -----------------------------------------------------------------------------
class ArticleListScreen extends StatefulWidget {
  const ArticleListScreen({super.key});

  @override
  State<ArticleListScreen> createState() => _ArticleListScreenState();
}

class _ArticleListScreenState extends State<ArticleListScreen> {
  final ArticleStore _store = ArticleStore();
  final TextEditingController _urlController = TextEditingController();

  @override
  void dispose() {
    _urlController.dispose();
    _store.dispose();
    super.dispose();
  }

  void _handleSubmit() async {
    final url = _urlController.text;
    if (url.isEmpty) return;
    await _store.submitUrl(url);
    // Only clear the field on success (no error) — if validation/server
    // failed, keep the text so the person can fix it instead of retyping.
    if (_store.errorMessage == null) {
      _urlController.clear();
    }
    if (mounted) FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Read Later')),
      body: SafeArea(
        child: Column(
          children: [
            _buildInputBar(),
            Expanded(
              child: ListenableBuilder(
                listenable: _store,
                builder: (context, _) {
                  if (_store.isRestoring) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (_store.errorMessage != null) {
                    return _buildErrorState(_store.errorMessage!);
                  }
                  if (_store.articles.isEmpty && !_store.isLoading) {
                    return _buildEmptyState();
                  }
                  return _buildArticleList();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputBar() {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _urlController,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _handleSubmit(),
              decoration: InputDecoration(
                hintText: 'Paste an article URL...',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                prefixIcon: const Icon(Icons.link),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
            ),
          ),
          const SizedBox(width: 12),
          ListenableBuilder(
            listenable: _store,
            builder: (context, _) {
              return FilledButton(
                onPressed: _store.isLoading ? null : _handleSubmit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _store.isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Save'),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildArticleList() {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: _store.articles.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final article = _store.articles[index];
        return _ArticleCard(
          article: article,
          onDismiss: () => _store.removeArticle(article),
        );
      },
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bookmark_border, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            Text(
              'No saved articles yet.\nPaste a link above to get started.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: Colors.red.shade400),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _store.dismissError,
              child: const Text('Dismiss'),
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// ARTICLE CARD WIDGET
// -----------------------------------------------------------------------------
class _ArticleCard extends StatelessWidget {
  final Article article;
  final VoidCallback onDismiss;

  const _ArticleCard({required this.article, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: ValueKey(article.url + article.title),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDismiss(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: Colors.red.shade400,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      child: Card(
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      article.title,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!article.scrapedSuccessfully)
                    Tooltip(
                      message: 'Auto-summary unavailable; showing placeholder',
                      child: Icon(Icons.info_outline, size: 18, color: Colors.orange.shade600),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                article.url,
                style: TextStyle(color: Colors.blue.shade700, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              Text(
                article.summary,
                style: TextStyle(color: Colors.grey.shade800, fontSize: 14, height: 1.4),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
