import 'package:flutter_test/flutter_test.dart';

import 'package:rust_flutter_ui/app_state.dart';
import 'package:rust_flutter_ui/src/rust/api/chat.dart' as rust_chat;

/// 回归：用户反馈的「任何类型文件都可能卡死 / 进度条不动 / 取消后又残存」。
///
/// 这些现象在 Rust 侧的根因是「发送端只靠 ACK 推进，没有 ACK 就永远不动」；
/// 在 Dart 侧的根因是「取消这个用户意图只存在内存里，重启即失忆」。
/// Rust 侧的重启/判死逻辑由 `api::transfer::tests` 的三条用例钉住，
/// 这里钉住 Dart 侧的状态还原契约 —— 两侧合起来才闭环。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppState state() {
    final s = AppState.instance;
    s.chatReady = true;
    return s;
  }

  rust_chat.MessageDto fileDto(String msgId, String name, int size) =>
      rust_chat.MessageDto(
        id: msgId,
        peerId: 'peer-a',
        seq: 0,
        fromMe: true,
        kind: 3,
        text: '[文件] $name',
        fileName: name,
        fileSize: size,
        tsMs: 1760000000000,
        delivered: true,
      );

  test('取消的文件重启后不得复活成「已完成」', () {
    final s = state();
    // 用户取消了这条发送：台账落 cancelled（真实路径见 cancelTransfer）。
    s.debugRecordTransferOutcome('fid-cancelled', cancelled: true);
    expect(
      s.debugIsCancelledFileMsg('file-fid-cancelled'),
      isTrue,
      reason: '取消意图必须能被逐条消息判定（否则历史里筛不掉它）',
    );

    final restored = s.debugToChatMessage(fileDto('file-fid-cancelled', 'a.pdf', 10));
    expect(
      restored.cancelled,
      isTrue,
      reason: '台账记过 cancelled 的消息必须按取消态还原，不能按已完成 100%',
    );
    expect(
      restored.progress,
      0.0,
      reason: '取消的消息不该显示成满进度（那正是「撤销残存」的观感）',
    );
  });

  test('没有台账记录的历史仍按完成态还原（不能倒退成 0%）', () {
    final s = state();
    final restored = s.debugToChatMessage(fileDto('file-fid-old', 'b.pdf', 10));
    expect(restored.cancelled, isFalse);
    expect(
      restored.progress,
      1.0,
      reason: '旧版本留下的历史没有台账，按完成态还原才不会「刷新后回到 0%」',
    );
  });

  test('失败记录与取消记录互不污染', () {
    final s = state();
    s.debugRecordTransferOutcome('fid-failed', failed: true);
    final failedMsg = s.debugToChatMessage(fileDto('file-fid-failed', 'c.pdf', 10));
    expect(failedMsg.failed, isTrue);
    expect(failedMsg.cancelled, isFalse, reason: '失败不等于取消');

    s.debugRecordTransferOutcome('fid-cancel-2', cancelled: true);
    final cancelledMsg =
        s.debugToChatMessage(fileDto('file-fid-cancel-2', 'd.pdf', 10));
    expect(cancelledMsg.cancelled, isTrue);
    expect(cancelledMsg.failed, isFalse, reason: '取消不是失败（不该显示红条）');
  });

  test('取消消息的 id 命中过滤集合，普通消息不命中', () {
    final s = state();
    s.debugRecordTransferOutcome('fid-x', cancelled: true);
    expect(s.debugIsCancelledFileMsg('file-fid-x'), isTrue);
    expect(s.debugIsCancelledFileMsg('file-fid-other'), isFalse);
    // 非文件消息（文本）永不受影响
    expect(s.debugIsCancelledFileMsg('me-42'), isFalse);
  });
}
