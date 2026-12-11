/// How the selected tags are combined when filtering records.
///
/// The enum index is persisted in the database and in backups, so only append
/// new values.
enum TagLogic {
  /// AND: every selected tag must be on the record.
  and,

  /// OR: at least one selected tag must be on the record.
  or,

  /// NOT ANY: the record must carry none of the selected tags.
  not,

  /// NOT ALL: the record must not carry every selected tag.
  notAll;

  /// AND or OR, the values used by the old single-group include filter.
  bool get isAndOr => this == TagLogic.and || this == TagLogic.or;

  /// NOT or NOT ALL, the values used by the old excluded-tags group.
  bool get isNotOrNotAll => this == TagLogic.not || this == TagLogic.notAll;

  /// Whether [recordTags] passes this logic against [selectedTags].
  bool matches(Set<String> recordTags, Iterable<String> selectedTags) {
    switch (this) {
      case TagLogic.and:
        return selectedTags.every(recordTags.contains);
      case TagLogic.or:
        return selectedTags.any(recordTags.contains);
      case TagLogic.not:
        return !selectedTags.any(recordTags.contains);
      case TagLogic.notAll:
        return !selectedTags.every(recordTags.contains);
    }
  }

  /// Reads a value stored by [index], falling back to AND for values written
  /// by a newer version or a corrupt backup.
  static TagLogic fromStoredValue(int? value) =>
      value != null && value >= 0 && value < values.length
          ? values[value]
          : TagLogic.and;
}
