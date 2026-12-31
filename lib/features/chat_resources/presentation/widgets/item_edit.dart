// 描述条目编辑页交还给上一页的结果：改过的条目，或删除它。

/// What the editor of one item hands back to the list being edited.
sealed class ItemEdit<T> {
  const ItemEdit();
}

final class ItemChanged<T> extends ItemEdit<T> {
  const ItemChanged(this.value);
  final T value;
}

final class ItemRemoved<T> extends ItemEdit<T> {
  const ItemRemoved();
}

/// Carries out [edit] on the item at [index] of [items].
void applyItemEdit<T>(List<T> items, int index, ItemEdit<T> edit) {
  switch (edit) {
    case ItemChanged(:final value):
      items[index] = value;
    case ItemRemoved():
      items.removeAt(index);
  }
}
