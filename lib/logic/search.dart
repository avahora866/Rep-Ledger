final _separators = RegExp(r'[\s-]+');

/// Whether [name] contains every word of [query], ignoring case, spaces and
/// hyphens, so "pushup" finds "Push ups". An empty query matches everything.
bool matchesSearch(String name, String query) {
  final target = name.toLowerCase().replaceAll(_separators, '');
  return query.toLowerCase().split(_separators).every(target.contains);
}
