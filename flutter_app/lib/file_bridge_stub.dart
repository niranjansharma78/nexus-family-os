import 'dart:typed_data';

class PickedLocalFile {
  final String name;
  final Uint8List bytes;
  const PickedLocalFile(this.name,this.bytes);
}

class LocalFileBridge {
  static Future<PickedLocalFile?> pickStatement() async =>
      throw UnsupportedError('File selection is not available on this platform');


  static Future<List<Map<String,dynamic>>> scanFinancialSms({int days=14}) async =>
      throw UnsupportedError('SMS transaction capture is available only in the Android app');

  static Future<void> savePdf(String name, Uint8List bytes) async =>
      throw UnsupportedError('File saving is not available on this platform');
}
