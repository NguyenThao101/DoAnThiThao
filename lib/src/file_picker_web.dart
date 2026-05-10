// Web implementation using an <input type="file"> element
import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:convert';

Future<Map<String, Object>?> pickImageBytes() async {
  final completer = Completer<Map<String, Object>?>();

  final input = html.FileUploadInputElement();
  input.accept = 'image/*';
  input.multiple = false;

  input.onChange.listen((event) {
    final files = input.files;
    if (files == null || files.isEmpty) {
      completer.complete(null);
      return;
    }
    final file = files.first;
    final reader = html.FileReader();
    reader.onLoad.listen((e) {
      final result = reader.result;
      print('FileReader.result runtimeType: ${result.runtimeType}');
      try {
        Uint8List bytes;
        if (result is ByteBuffer) {
          bytes = result.asUint8List();
        } else if (result is Uint8List) {
          bytes = result;
        } else if (result is List<int>) {
          bytes = Uint8List.fromList(List<int>.from(result));
        } else if (result is String) {
          // data URL like: data:<mime>;base64,XXXXX
          final dataUrl = result as String;
          final commaIndex = dataUrl.indexOf(',');
          if (commaIndex != -1) {
            final base64Part = dataUrl.substring(commaIndex + 1);
            bytes = base64Decode(base64Part);
          } else {
            completer.completeError('Unsupported data format');
            return;
          }
        } else if (result is html.Blob) {
          // Shouldn't happen for readAsArrayBuffer, but handle by reading as array buffer again
          final blob = result as html.Blob;
          final fr = html.FileReader();
          fr.onLoad.listen((ev) {
            final r2 = fr.result;
            if (r2 is ByteBuffer) {
              completer.complete({'bytes': r2.asUint8List(), 'name': file.name});
            } else {
              completer.completeError('Unsupported blob result type: ${r2.runtimeType}');
            }
          });
          fr.onError.listen((ev) {
            completer.completeError('Failed to read blob');
          });
          fr.readAsArrayBuffer(blob);
          return;
        } else {
          completer.completeError('Unsupported file result type: ${result.runtimeType}');
          return;
        }

        completer.complete({'bytes': bytes, 'name': file.name});
      } catch (err) {
        completer.completeError('Failed to decode file: $err');
      }
    });
    reader.onError.listen((e) {
      completer.completeError('Failed to read file');
    });
    // Use readAsArrayBuffer first; fallback to readAsDataUrl if needed by browser
    try {
      reader.readAsArrayBuffer(file);
    } catch (e) {
      // fallback
      reader.readAsDataUrl(file);
    }
  });

  // Trigger the file picker
  input.click();

  return completer.future;
}

Future<List<Map<String, Object>>> pickMultipleImagesBytes() async {
  final completer = Completer<List<Map<String, Object>>>();

  final input = html.FileUploadInputElement();
  input.accept = 'image/*';
  input.multiple = true;

  input.onChange.listen((event) {
    final files = input.files;
    if (files == null || files.isEmpty) {
      completer.complete([]);
      return;
    }
    final results = <Map<String, Object>>[];
    int processed = 0;

    for (final file in files) {
      final reader = html.FileReader();
      reader.onLoad.listen((e) {
        final result = reader.result;
        try {
          Uint8List bytes;
          if (result is ByteBuffer) {
            bytes = result.asUint8List();
          } else if (result is Uint8List) {
            bytes = result;
          } else if (result is List<int>) {
            bytes = Uint8List.fromList(List<int>.from(result));
          } else if (result is String) {
            // data URL like: data:<mime>;base64,XXXXX
            final dataUrl = result as String;
            final commaIndex = dataUrl.indexOf(',');
            if (commaIndex != -1) {
              final base64Part = dataUrl.substring(commaIndex + 1);
              bytes = base64Decode(base64Part);
            } else {
              completer.completeError('Unsupported data format');
              return;
            }
          } else {
            completer.completeError('Unsupported file result type: ${result.runtimeType}');
            return;
          }

          results.add({'bytes': bytes, 'name': file.name});
          processed++;
          if (processed == files.length) {
            completer.complete(results);
          }
        } catch (err) {
          completer.completeError('Failed to decode file: $err');
        }
      });
      reader.onError.listen((e) {
        completer.completeError('Failed to read file');
      });
      // Use readAsArrayBuffer first; fallback to readAsDataUrl if needed by browser
      try {
        reader.readAsArrayBuffer(file);
      } catch (e) {
        // fallback
        reader.readAsDataUrl(file);
      }
    }
  });

  // Trigger the file picker
  input.click();

  return completer.future;
}
