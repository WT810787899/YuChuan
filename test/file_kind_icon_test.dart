import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/models.dart';

/// 气泡卡片按**大类**给图标与配色（用户要求：音频 / 文档 / 程序 各自单独定义
/// 卡片图标，不能统统落到「通用文件」那一张）。
///
/// 打红条件写在每条断言上。
void main() {
  test('音频 / 文档 / 程序 各自落到不同大类', () {
    expect(fileKindOf('mp3'), FileKind.audio, reason: 'mp3 是音频');
    expect(fileKindOf('wav'), FileKind.audio, reason: 'wav 是音频');
    expect(fileKindOf('flac'), FileKind.audio, reason: 'flac 是音频');
    expect(fileKindOf('docx'), FileKind.document, reason: 'docx 是文档');
    expect(fileKindOf('txt'), FileKind.document, reason: 'txt 是文档');
    expect(fileKindOf('exe'), FileKind.program, reason: 'exe 是程序');
    expect(fileKindOf('apk'), FileKind.program, reason: 'apk 是程序（安装包）');
    expect(fileKindOf('ps1'), FileKind.program, reason: '脚本算程序');
    expect(fileKindOf(''), FileKind.other, reason: '无后缀 = 其他');
    expect(fileKindOf('qqq'), FileKind.other, reason: '认不出的后缀不许瞎归类');
  });

  test('大小写不敏感（卡片上的后缀可能来自任意来源）', () {
    expect(fileKindOf('MP3'), FileKind.audio);
    expect(extIcon('MP3'), extIcon('mp3'));
    expect(extColor('PDF'), extColor('pdf'));
  });

  test('三类各有专属图标，且互不相同', () {
    final audio = extIcon('mp3');
    final doc = extIcon('docx');
    final program = extIcon('exe');
    final other = extIcon('qqq');

    expect(audio, Icons.audiotrack, reason: '音频用音符图标');
    expect(doc, Icons.description, reason: '文档用文档图标');
    expect(program, Icons.terminal, reason: '程序用终端图标');
    expect(other, Icons.insert_drive_file, reason: '认不出的才是通用文件');
    expect(<IconData>{audio, doc, program, other}.length, 4,
        reason: '打红条件：三类 + 兜底 共用一个图标就失去「单独定义」的意义');
  });

  test('少数后缀保留自己的图标（pdf 红、apk 安卓）', () {
    expect(extIcon('pdf'), Icons.picture_as_pdf);
    expect(extColor('pdf'), const Color(0xFFEF4444));
    expect(extIcon('apk'), Icons.android);
    expect(extColor('apk'), const Color(0xFF14B8A6));
  });

  test('同一大类共用一个色（图标 / 底片 / 边框都取它）', () {
    expect(extColor('mp3'), extColor('wav'), reason: '音频内部同色');
    expect(extColor('docx'), extColor('txt'), reason: '文档内部同色');
    expect(extColor('exe'), extColor('msi'), reason: '程序内部同色');
    final colors = <Color>{
      extColor('mp3'),
      extColor('docx'),
      extColor('exe'),
      extColor('png'),
      extColor('mp4'),
      extColor('zip'),
    };
    expect(colors.length, 6,
        reason: '打红条件：任意两类撞色，卡片就分不出类型了');
  });

  test('既有类型没被改坏（回归护栏）', () {
    expect(fileKindOf('png'), FileKind.image);
    expect(extIcon('png'), Icons.image);
    expect(extColor('png'), const Color(0xFF10B981));
    expect(extIcon('mp4'), Icons.movie);
    expect(extColor('mp4'), const Color(0xFF8B5CF6));
    expect(extIcon('zip'), Icons.folder_zip);
    expect(extColor('zip'), const Color(0xFFF59E0B));
  });
}
