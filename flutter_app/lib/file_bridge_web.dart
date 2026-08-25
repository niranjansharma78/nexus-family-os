import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

class PickedLocalFile {
  final String name;
  final Uint8List bytes;
  const PickedLocalFile(this.name,this.bytes);
}

class LocalFileBridge {
  static Future<PickedLocalFile?> pickStatement() {
    final completer=Completer<PickedLocalFile?>();
    final input=html.FileUploadInputElement()
      ..accept='.csv,.txt,.xls,.xlsx,.pdf'
      ..multiple=false;
    input.onChange.first.then((_){
      final files=input.files;
      if(files==null||files.isEmpty){
        completer.complete(null);
        return;
      }
      final f=files.first;
      final reader=html.FileReader();
      reader.onLoad.first.then((_){
        final value=reader.result;
        if(value is ByteBuffer){
          completer.complete(PickedLocalFile(f.name,Uint8List.view(value)));
        }else{
          completer.completeError(Exception('Could not read selected file'));
        }
      });
      reader.onError.first.then((_)=>
        completer.completeError(Exception('Could not read selected file')));
      reader.readAsArrayBuffer(f);
    });
    input.click();
    return completer.future;
  }


  static Future<List<Map<String,dynamic>>> scanFinancialSms({int days=14}) async =>
      throw UnsupportedError('SMS transaction capture is available only in the Android app');

  static Future<void> savePdf(String name, Uint8List bytes) async {
    final blob=html.Blob([bytes],'application/pdf');
    final url=html.Url.createObjectUrlFromBlob(blob);
    final anchor=html.AnchorElement(href:url)
      ..download=name.endsWith('.pdf')?name:'$name.pdf'
      ..style.display='none';
    html.document.body?.children.add(anchor);
    anchor.click();
    anchor.remove();
    html.Url.revokeObjectUrl(url);
  }
}
