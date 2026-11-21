import 'package:flutter/foundation.dart';

/// Page-local state for the character library.
///
/// Navigation belongs to the app shell; this view model only owns what the
/// library page itself must rebuild for.
class LibraryViewModel extends ChangeNotifier {
  String _query = '';

  String get query => _query;

  void updateQuery(String value) {
    if (value == _query) return;
    _query = value;
    notifyListeners();
  }

  void clearQuery() {
    if (_query.isEmpty) return;
    _query = '';
    notifyListeners();
  }
}
