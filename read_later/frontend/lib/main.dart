import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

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
      // The backend field is `scrapedSuccessfully`; default to false if
      // it's ever missing, favoring the "safe"/pessimistic assumption.
      scrapedSuccessfully: json['scrapedSuccessfully'] as bool? ?? false,
    );
  }
}

// -----------------------------------------------------------------------------
// STATE MANAGEMENT — ChangeNotifier
// -----------------------------------------------------------------------------
class ArticleStore extends ChangeNotifier {
  // Use 10.0.2.2 for Android emulator, or your machine's LAN IP for a
  // physical device. For iOS simulator / desktop, 'localhost' works fine.
  static const String _baseUrl = 'http://10.0.2.2:8081';

  final List<Article> articles = [];
  bool isLoading = false;
  String? errorMessage;

  // async/await: Dart's syntax for writing asynchronous code that reads like
  // synchronous code. `Future<void>` signals this function completes with
  // no return value, at some point in the future.
  Future<void> submitUrl(String url) async {
    if (url.trim().isEmpty) return;

    isLoading = true;
    errorMessage = null;
    notifyListeners(); // rebuild UI immediately to show the loading spinner

    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/summarize'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'url': url.trim()}),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> decoded = jsonDecode(response.body);
        final article = Article.fromJson(decoded);
        // Insert newest articles at the top of the list.
        articles.insert(0, article);
      } else {
        errorMessage = 'Server returned ${response.statusCode}';
      }
    } catch (e) {
      // Covers network failures (server not running, no internet, DNS, etc).
      errorMessage = 'Failed to reach server: $e';
    } finally {
      // finally guarantees isLoading is always reset, even if an exception
      // was thrown above — preventing the spinner from getting "stuck".
      isLoading = false;
      notifyListeners();
    }
  }

  void removeArticle(Article article) {
    articles.remove(article);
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
    _urlController.dispose(); // always dispose controllers to avoid leaks
    _store.dispose();
    super.dispose();
  }

  void _handleSubmit() async {
    final url = _urlController.text;
    if (url.isEmpty) return;
    await _store.submitUrl(url);
    _urlController.clear();
    FocusScope.of(context).unfocus(); // dismiss the keyboard after submit
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Read Later')),
      body: SafeArea(
        child: Column(
          children: [
            _buildInputBar(),
            // ListenableBuilder scopes rebuilds to just this subtree
            // whenever _store.notifyListeners() fires — the rest of the
            // screen (like the AppBar) never rebuilds unnecessarily.
            Expanded(
              child: ListenableBuilder(
                listenable: _store,
                builder: (context, _) {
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
          // ListenableBuilder here disables the button and swaps in a
          // spinner while a request is in flight, driven purely by state.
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
              onPressed: () {
                _store.errorMessage = null;
                _store.notifyListeners();
              },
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
    // Dismissible lets users swipe-to-delete, a common mobile-native pattern.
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
