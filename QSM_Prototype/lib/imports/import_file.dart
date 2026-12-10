import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:path/path.dart' as path;
import 'package:xml/xml.dart';

import 'import_model.dart';

ImportWorkbook readImportWorkbook(String fileName, Uint8List bytes) {
  final sheets = switch (path.extension(fileName).toLowerCase()) {
    '.csv' => [_readCsv(bytes)],
    '.xlsx' => _readXlsx(bytes),
    _ => throw const FormatException('Choisis un fichier .xlsx ou .csv.'),
  };
  final populated = sheets.whereType<ImportSheet>().toList();
  if (populated.isEmpty) {
    throw const FormatException(
        'Le fichier ne contient aucune feuille de données.');
  }
  return ImportWorkbook(fileName, populated);
}

ImportSheet? _sheet(String name, Iterable<ImportRow> rows) {
  final nonempty = rows.where((row) => !row.isEmpty).toList();
  return nonempty.isEmpty
      ? null
      : ImportSheet(name, nonempty.first, nonempty.skip(1));
}

String _decodeCsv(Uint8List bytes) {
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    if (bytes.length.isOdd) {
      throw const FormatException('L’encodage du fichier CSV est incomplet.');
    }
    final data = ByteData.sublistView(bytes);
    final endian = bytes[0] == 0xff ? Endian.little : Endian.big;
    return String.fromCharCodes([
      for (var i = 2; i < bytes.length; i += 2) data.getUint16(i, endian),
    ]);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

ImportSheet? _readCsv(Uint8List bytes) {
  var text = _decodeCsv(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final separator =
      RegExp(r'^sep=([,;\t])\n', caseSensitive: false).firstMatch(text);
  if (separator != null) text = text.substring(separator.end);
  final delimiter = separator?.group(1) ?? _detectDelimiter(text);
  final parsed = CsvToListConverter(
    fieldDelimiter: delimiter,
    eol: '\n',
    shouldParseNumbers: false,
    allowInvalid: false,
  ).convert(text);
  var line = separator == null ? 1 : 2;
  final lines = [line];
  var quoted = false;
  for (final code in text.codeUnits) {
    if (code == 34) quoted = !quoted;
    if (code == 10) {
      line++;
      if (!quoted) lines.add(line);
    }
  }
  if (parsed.length > lines.length) {
    throw const FormatException(
        'Le fichier CSV contient des guillemets mal placés.');
  }
  return _sheet('CSV', [
    for (var i = 0; i < parsed.length; i++)
      ImportRow(lines[i], parsed[i].map((value) => value?.toString() ?? '')),
  ]);
}

String _detectDelimiter(String csv) {
  final header = csv.replaceFirst(RegExp(r'^(?:[ \t]*\n)+'), '');
  final counts = {';': 0, ',': 0, '\t': 0};
  var quoted = false;
  for (var i = 0; i < header.length; i++) {
    final char = header[i];
    if (char == '"') quoted = !quoted;
    if (!quoted && char == '\n') break;
    if (!quoted && counts.containsKey(char)) counts[char] = counts[char]! + 1;
  }
  return counts.keys.reduce((a, b) => counts[a]! >= counts[b]! ? a : b);
}

List<ImportSheet?> _readXlsx(Uint8List bytes) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final parts = {
      for (final entry in archive)
        if (entry.isFile) entry.name: entry,
    };
    XmlElement read(String name) {
      final entry = parts[name];
      if (entry == null) {
        throw const FormatException('Le classeur Excel est incomplet.');
      }
      return XmlDocument.parse(utf8.decode(entry.content)).rootElement;
    }

    final workbookPart = parts.containsKey('_rels/.rels')
        ? _relationships(read('_rels/.rels'), '')
            .values
            .where((rel) => rel.type.endsWith('/officeDocument'))
            .firstOrNull
            ?.part
        : null;
    final workbook = workbookPart ?? 'xl/workbook.xml';
    final relPath = path.posix.join(path.posix.dirname(workbook), '_rels',
        '${path.posix.basename(workbook)}.rels');
    final relationships = _relationships(read(relPath), workbook);
    final sharedPart = relationships.values
        .where((rel) => rel.type.endsWith('/sharedStrings'))
        .firstOrNull
        ?.part;
    final strings = [
      if (sharedPart != null)
        for (final value in _children(read(sharedPart), 'si')) _richText(value),
    ];
    final sheets = _children(read(workbook), 'sheets').firstOrNull;
    if (sheets == null) return [];
    return [
      for (final element in _children(sheets, 'sheet'))
        if (relationships[_attribute(element, 'id')] case final rel?
            when rel.type.endsWith('/worksheet'))
          _readWorksheet(_attribute(element, 'name') ?? 'Feuille',
              read(rel.part), strings),
    ];
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException(
        'Ce fichier n’a pas pu être lu comme classeur Excel .xlsx.');
  }
}

Map<String, ({String part, String type})> _relationships(
    XmlElement root, String source) {
  final result = <String, ({String part, String type})>{};
  for (final rel in _children(root, 'Relationship')) {
    final target = _attribute(rel, 'Target');
    final type = _attribute(rel, 'Type');
    final id = _attribute(rel, 'Id');
    if (_attribute(rel, 'TargetMode') == 'External' ||
        target == null ||
        id == null ||
        type == null) {
      continue;
    }
    final resolved = target.startsWith('/')
        ? target.substring(1)
        : path.posix.join(path.posix.dirname(source), target);
    result[id] = (part: path.posix.normalize(resolved), type: type);
  }
  return result;
}

ImportSheet? _readWorksheet(
    String name, XmlElement worksheet, List<String> shared) {
  final data = _children(worksheet, 'sheetData').firstOrNull;
  if (data == null) return null;
  var line = 0;
  final rows = <ImportRow>[];
  for (final row in _children(data, 'row')) {
    line = int.tryParse(_attribute(row, 'r') ?? '') ?? line + 1;
    var column = -1;
    final values = <String>[];
    final invalid = <int>{};
    for (final cell in _children(row, 'c')) {
      final reference = _attribute(cell, 'r');
      column = reference == null ? column + 1 : _columnIndex(reference);
      final type = _attribute(cell, 't');
      final raw = _children(cell, 'v').firstOrNull?.innerText;
      final formula = _children(cell, 'f').isNotEmpty;
      var value = raw ?? '';
      if (type == 's' && raw != null) {
        final index = int.tryParse(raw);
        if (index == null || index < 0 || index >= shared.length) {
          throw const FormatException(
              'Une chaîne du classeur est introuvable.');
        }
        value = shared[index];
      } else if (type == 'inlineStr') {
        final inline = _children(cell, 'is').firstOrNull;
        value = inline == null ? '' : _richText(inline);
      } else if (type == 'b') {
        value = raw == '1' ? 'VRAI' : 'FAUX';
      }
      if (type == 'e' || (formula && (raw == null || raw.isEmpty))) {
        invalid.add(column);
        if (value.isEmpty) value = 'Formule sans résultat';
      }
      if (value.isEmpty) continue;
      while (values.length <= column) {
        values.add('');
      }
      values[column] = value;
    }
    rows.add(ImportRow(line, values, invalidCells: invalid));
  }
  return _sheet(name, rows);
}

int _columnIndex(String reference) {
  final letters = RegExp(r'^[A-Z]+').stringMatch(reference);
  if (letters == null || letters.length > 3) {
    throw const FormatException('Une adresse de cellule Excel est invalide.');
  }
  var number = 0;
  for (final letter in letters.codeUnits) {
    number = number * 26 + letter - 64;
  }
  if (number > 16384) {
    throw const FormatException('Une colonne dépasse la limite Excel.');
  }
  return number - 1;
}

String _richText(XmlElement root) => [
      for (final element in root.childElements)
        if (element.name.local == 't')
          element.innerText
        else if (element.name.local == 'r')
          for (final text in _children(element, 't')) text.innerText,
    ].join();

Iterable<XmlElement> _children(XmlElement element, String name) =>
    element.childElements.where((child) => child.name.local == name);

String? _attribute(XmlElement element, String name) => element.attributes
    .where((attribute) => attribute.name.local == name)
    .firstOrNull
    ?.value;
