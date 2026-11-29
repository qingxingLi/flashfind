// 连接复用回归：`Dio` 的 HttpClient 必须跟着实例活，不是每个请求新建再 force-close。
//
// ── 锁两件事 ──────────────────────────────────────────────────────────
// 1. **连续请求复用同一条连接**：服务端看到的 remotePort 应当只有一个。
//    以前每个请求 `HttpClient()` + `close(force: true)`，而 WebDAV 列目录、
//    品牌设备的搜索都是「一次操作十几次请求」，每次都要重做 TCP + TLS 握手。
// 2. **取消只作用于那一个请求**：取消之后紧接着的普通请求必须成功。
//    旧实现里 `abort()` 会 `client.close(force: true)`，同一实例上还在飞的
//    其它请求会被一起掐死 —— 换成共享池之后这条边界必须由测试守住，
//    否则「一次超时把同来源的下一个请求也弄死」只会在真机上偶发。
//
// 两条一起才等于「复用安全」：只要有一条红，共享池这条路就不能上。
//
// 用法：
//   dart run test_transport_pool.dart

import 'dart:async';
import 'dart:io';

import 'lib/dio_compat.dart';
import 'lib/protocol.dart';

int _passed = 0, _failed = 0;

void check(String name, bool ok, [String? detail]) {
  ok ? _passed++ : _failed++;
  print('  ${ok ? "ok  " : "FAIL"} $name${detail == null ? '' : '（$detail）'}');
}

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  // 每个请求的 remotePort 就是「这一条 TCP 连接」的身份：端口数 = 连接数。
  final ports = <int>[];
  server.listen((req) async {
    ports.add(req.connectionInfo!.remotePort);
    final slow = req.uri.path == '/slow';
    if (slow) await Future<void>.delayed(const Duration(milliseconds: 500));
    try {
      req.response.headers.contentType = ContentType.json;
      req.response.write('{"ok":true}');
      await req.response.close();
    } catch (_) {
      // 被取消的请求：对端已经没了，写响应失败是预期结果。
    }
  });

  final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}'))
    ..allowInsecureHTTP = true;
  try {
    for (var i = 0; i < 3; i++) {
      await dio.get('/a');
    }
    check('三次连续请求复用同一条连接', ports.toSet().length == 1,
        '看到 ${ports.toSet().length} 条连接');

    // 取消一个在途请求，然后立刻用同一个实例再发一个。
    final token = Cancellation();
    dio.cancellation = token;
    final inFlight = dio.get('/slow');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    token.cancel('用户取消');
    var cancelled = false;
    try {
      await inFlight;
    } catch (_) {
      cancelled = true;
    }
    check('在途请求确实被取消（不是等它跑完）', cancelled);
    dio.cancellation = null;
    final after = await dio.get('/after');
    check('取消之后同一实例的请求仍然成功', after.statusCode == 200,
        'status=${after.statusCode}');
  } finally {
    dio.close(force: true);
    await server.close(force: true);
  }
  print('transport-pool: $_passed 项通过，$_failed 项失败');
  if (_failed > 0) exitCode = 1;
}
