// 管理角色详情页的当前角色、选中开场白与“继续最近对话”可用性。
import 'package:flutter/foundation.dart';

import '../../domain/models/character_card.dart';

/// Answers whether any saved conversation exists for a character id.
typedef CharacterConversationLookup = Future<bool> Function(String characterId);

class CharacterDetailViewModel extends ChangeNotifier {
  CharacterDetailViewModel(this._card, {this._hasConversation});

  final CharacterConversationLookup? _hasConversation;
  CharacterCard _card;
  int _selectedOpening = 0;
  bool _canResume = false;
  bool _disposed = false;
  int _lookup = 0;

  CharacterCard get card => _card;
  int get selectedOpening => _selectedOpening;
  bool get canResume => _canResume;

  List<String> get openings => [
    _card.openingMessage,
    ..._card.alternateGreetings,
  ];

  Future<void> load() async {
    final lookup = _hasConversation;
    if (lookup == null) return;
    final request = ++_lookup;
    final id = _card.id;
    bool found;
    try {
      found = await lookup(id);
    } on Exception {
      found = false;
    }
    if (_disposed || request != _lookup || id != _card.id) return;
    if (found != _canResume) {
      _canResume = found;
      notifyListeners();
    }
  }

  void selectOpening(int index) {
    if (_disposed || index < 0 || index >= openings.length) return;
    if (index == _selectedOpening) return;
    _selectedOpening = index;
    notifyListeners();
  }

  /// Replaces the card after an edit; keeps the selection when it still fits.
  void replaceCard(CharacterCard next) {
    if (_disposed) return;
    _card = next;
    if (_selectedOpening >= openings.length) _selectedOpening = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
