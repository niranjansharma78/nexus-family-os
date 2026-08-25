import 'dart:typed_data';
import 'package:flutter/services.dart';

class PickedLocalFile {
  final String name;
  final Uint8List bytes;
  const PickedLocalFile(this.name,this.bytes);
}

class LocalFileBridge {
  static const MethodChannel _channel=MethodChannel('nexus.family/files');

  static Future<PickedLocalFile?> pickStatement() async {
    final result=await _channel.invokeMethod<Map<Object?,Object?>>('pickStatement');
    if(result==null)return null;
    final name='${result['name']??'statement'}';
    final raw=result['bytes'];
    if(raw is! Uint8List)throw Exception('Selected file data could not be read');
    return PickedLocalFile(name,raw);
  }


  static Future<List<Map<String,dynamic>>> scanFinancialSms({int days=14}) async {
    final raw=await _channel.invokeMethod<List<dynamic>>(
      'scanFinancialSms',{'days':days});
    if(raw==null)return [];
    return raw.map((x)=>Map<String,dynamic>.from(x as Map)).toList();
  }

  static Future<void> savePdf(String name, Uint8List bytes) async {
    await _channel.invokeMethod<void>('savePdf',{
      'name':name.endsWith('.pdf')?name:'$name.pdf',
      'bytes':bytes,
    });
  }
}
