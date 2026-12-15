import 'theme.dart';

/// Renders a listbox the project owns, so the OS dropdown never appears.
///
/// The hidden input keeps the same `id` (and optional `name`) a `<select>`
/// would have, so existing form code reads `element.value` unchanged; picking
/// an option dispatches a bubbling `change` event on it. Pair with
/// `L.initDropdowns()` from `/assets/app.js`.
String dropdown({
  required String id,
  required Map<String, String> options,
  String value = '',
  String? ariaLabel,
  String? name,
  bool disabled = false,
}) {
  if (options.isEmpty) throw ArgumentError('dropdown needs at least one option');
  final selectedKey = options.containsKey(value) ? value : options.keys.first;
  final selectedLabel = options[selectedKey]!;
  final items = options.entries.map((entry) {
    final active = entry.key == selectedKey;
    return '<button class="dropdown-option${active ? ' active' : ''}" type="button"'
        ' role="option" data-value="${_attr(entry.key)}"'
        ' aria-selected="${active ? 'true' : 'false'}">${_text(entry.value)}</button>';
  }).join();
  return '''
<div class="dropdown" data-dropdown>
  <input type="hidden" id="$id"${name == null ? '' : ' name="$name"'} value="${_attr(selectedKey)}"${disabled ? ' disabled' : ''}>
  <button class="dropdown-trigger" type="button" aria-haspopup="listbox"
          aria-expanded="false"${disabled ? ' disabled' : ''}${ariaLabel == null ? '' : ' aria-label="${_attr(ariaLabel)}"'}>
    <span class="dropdown-label">${_text(selectedLabel)}</span>
    ${uiIcon('chevron')}
  </button>
  <div class="dropdown-menu" role="listbox" hidden>$items</div>
</div>
''';
}

String _attr(String value) => _text(value).replaceAll('"', '&quot;');

String _text(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
