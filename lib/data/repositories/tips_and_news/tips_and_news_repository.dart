import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/features/tips_and_news/models/tips_and_news_model.dart';
import 'package:matricmate/utils/constants/app_timeouts.dart';
import 'package:matricmate/utils/exceptions/exception_handler.dart';
import 'package:matricmate/utils/network_manager/network_manager.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class TipsAndNewsRepository {
  TipsAndNewsRepository({
    DatabaseService? databaseService,
    SupabaseClient? supabaseClient,
    Future<bool> Function()? checkConnected,
  }) : _db = databaseService ?? DatabaseService.instance,
       _supabaseClient = supabaseClient,
       _checkConnected = checkConnected;

  final DatabaseService _db;
  final SupabaseClient? _supabaseClient;
  final Future<bool> Function()? _checkConnected;

  static const int _remoteLimit = 100;

  SupabaseClient get _sb => _supabaseClient ?? Supabase.instance.client;

  /// Returns true only when an authenticated Supabase user session with an
  /// active access token exists, avoiding unauthenticated `anon` RLS misses
  /// that return `[]` silently.
  bool get hasAuthenticatedUser {
    final user = _sb.auth.currentUser;
    final session = _sb.auth.currentSession;
    return user != null && session != null && session.accessToken.isNotEmpty;
  }

  bool _isAuthTokenError(Object error) {
    if (error is AuthException) return true;
    if (error is PostgrestException) {
      final code = (error.code ?? '').toUpperCase();
      final msg = error.message.toLowerCase();
      return code == 'PGRST301' ||
          code == '401' ||
          msg.contains('jwt expired') ||
          msg.contains('invalid jwt');
    }
    return false;
  }

  Future<List<Map<String, dynamic>>> _fetchPublishedRows() async {
    final rows = await _sb
        .from('tips_and_news')
        .select()
        .eq('is_published', true)
        .order('is_pinned', ascending: false)
        .order('created_at', ascending: false)
        .limit(_remoteLimit)
        .timeout(AppTimeouts.query);
    return List<Map<String, dynamic>>.from(rows);
  }

  /// Syncs latest tips and news from Supabase and stores in local SQLite.
  /// Not stream-based: all published tips and news are available to all students.
  /// When [throwOnError] is true (manual refresh), surfaces connectivity,
  /// auth, Supabase, or SQLite errors instead of silently falling back to cache.
  Future<List<TipsAndNewsModel>> syncFromRemote({
    bool throwOnError = false,
  }) async {
    if (!hasAuthenticatedUser) {
      if (throwOnError) {
        throw 'Please sign in to refresh tips & news.';
      }
      return await getLocalItems();
    }

    final isConnected = await (_checkConnected?.call() ??
        NetworkManager.instance.isConnected());
    if (!isConnected) {
      if (throwOnError) {
        throw 'No Internet connection!';
      }
      return await getLocalItems();
    }

    try {
      late final List<Map<String, dynamic>> rawList;
      try {
        rawList = await _fetchPublishedRows();
      } catch (e) {
        if (!_isAuthTokenError(e)) rethrow;
        // Self-heal when clock drift (behind UTC) caused a stale JWT rejection.
        await _sb.auth.refreshSession().timeout(AppTimeouts.auth);
        if (!hasAuthenticatedUser) {
          throw 'Please sign in to refresh tips & news.';
        }
        rawList = await _fetchPublishedRows();
      }

      if (rawList.isNotEmpty) {
        await _db.saveTipsAndNews(
          rawList,
          pruneMissing: rawList.length < _remoteLimit,
        );
      }

      return await getLocalItems();
    } catch (e) {
      if (throwOnError) {
        throw AppExceptionHandler.handle(e);
      }
      // Background sync falls back silently to offline SQLite cache
      return await getLocalItems();
    }
  }

  /// Retrieves items from local SQLite joined with local read tracking.
  Future<List<TipsAndNewsModel>> getLocalItems({String? category}) async {
    final rows = await _db.getTipsAndNews(category: category);
    return rows.map((r) => TipsAndNewsModel.fromJson(r)).toList();
  }

  /// Marks an item as read locally in SQLite. (0ms, 0 network).
  Future<void> markAsRead(int id) async {
    await _db.markTipOrNewsRead(id);
  }

  /// Marks all tips and news as read locally.
  Future<void> markAllAsRead() async {
    await _db.markAllTipsAndNewsRead();
  }

  /// Toggles personal user pin in local SQLite (0ms, 0 network).
  Future<bool> toggleUserPin(int id) async {
    return await _db.toggleTipOrNewsUserPin(id);
  }

  /// Deletes tips or news items locally and persists tombstones so refresh never re-inserts them.
  Future<void> deleteItems(List<int> ids) async {
    await _db.deleteTipsAndNews(ids);
  }

  /// Gets the count of unread items from local SQLite.
  Future<int> getUnreadCount() async {
    return await _db.getUnreadTipsAndNewsCount();
  }
}

