// Pure Dart strict HTTPS transport; live CLI requires explicit source origin.
// fixtures only; real NAS wire compatibility is still unverified.
import 'dart:convert';
import 'dart:io';
import 'protocol.dart';

class Endpoint {
  final Uri origin;
  final String trustIdentity;
  final SecurityContext? securityContext;
  Endpoint(String url,this.trustIdentity,{String? approvedCAPem}):origin=Uri.parse(url),securityContext=_context(approvedCAPem) {
    if(origin.scheme!='https'||origin.host.isEmpty||origin.userInfo.isNotEmpty||origin.query.isNotEmpty||origin.fragment.isNotEmpty||(origin.path.isNotEmpty&&origin.path!='/')||trustIdentity.isEmpty)throw const CoreError('UnsafeEndpoint');
  }
  static SecurityContext? _context(String? pem) {
    if (pem == null) return null; // Default OS root verification.
    try { return SecurityContext(withTrustedRoots:false)..setTrustedCertificatesBytes(utf8.encode(pem)); }
    catch (_) { throw const CoreError('InvalidTrustConfiguration'); }
  }
  Uri apiURL(String path) {
    if(!path.startsWith('/webapi/'))throw const CoreError('UnsafeApiPath');
    ApiDescriptor(path.substring('/webapi/'.length),2,'legacy');
    final target=origin.replace(path:path);
    if(target.host!=origin.host||target.port!=origin.port||target.scheme!=origin.scheme)throw const CoreError('OriginChanged');
    return target;
  }
}
class HttpTransport implements Transport {
  final Endpoint endpoint;
  final int maxResponseBytes;
  /// 连接池跟着传输层活。一个来源一个传输层实例（harness 连接时建、断开时丢），
  /// 所以复用到这里就是「复用同一台设备的连接」，不会跨来源串线。
  ///
  /// 以前每个请求都新建 HttpClient 再 force-close：一次 DSM 搜索要 6~30 次请求
  /// （就绪轮询 + 分页），这些 TCP + TLS 握手全白花。
  HttpClient? _pool;
  HttpTransport(this.endpoint,{this.maxResponseBytes=4*1024*1024});
  HttpClient _client()=>_pool??=HttpClient(context:endpoint.securityContext)
    // shortcut: 空闲 5s 即收（与 dio_compat 同口径）。一次搜索里的轮询间隔 500ms，
    // 池一直热；隔久了重新握手一次，比落在设备已关掉的 keep-alive 连接上安全。
    ..idleTimeout=const Duration(seconds:5);
  @override Future<Map<String,dynamic>> send(WireRequest r,Cancellation token) async {
    token.check();final client=_client();HttpClientRequest? request;HttpClientResponse? response;var drained=false;
    // 只 abort 这一个请求：共享池不能因为某个调用方取消就 force-close，
    // 同一来源上还可能有别的在途请求（例如搜索期间列共享）。
    void abort(){request?.abort(CoreError(token.reason));}
    // 拿到了响应头却没读正文：这条连接不能还回池子，直接摘下来销毁。
    // （abort 只在响应尚未完成时销毁连接，响应已到这一步它管不着。）
    void discard(){response?.detachSocket().then((socket)=>socket.destroy(),onError:(Object _){});}
    token.listeners.add(abort);
    try {
      request=await client.openUrl(r.httpMethod,endpoint.apiURL(r.path));token.check();
      request.followRedirects=false;
      request.headers.contentType=ContentType('application','x-www-form-urlencoded',charset:'utf-8');
      request.headers.set(HttpHeaders.acceptHeader,'application/json');
      // This device rejects a body-carried SynoToken with code 119; CSRF must be a header.
      final synoToken=r.fields['SynoToken'];
      if(synoToken!=null&&synoToken.isNotEmpty)request.headers.set('X-Syno-Token',synoToken);
      request.add(utf8.encode(r.encodedBody));
      final response0=await request.close();response=response0;token.check();
      if(response0.statusCode>=300&&response0.statusCode<400){discard();throw const CoreError('RedirectRejected');}
      if(response0.statusCode==401||response0.statusCode==403){discard();throw CoreError('HttpDenied',httpStatus:response0.statusCode);}
      if(response0.statusCode!=200){discard();throw CoreError('HttpFailure',httpStatus:response0.statusCode);}
      final bytes=<int>[];
      await for(final chunk in response0){token.check();if(bytes.length+chunk.length>maxResponseBytes)throw const CoreError('ResponseTooLarge');bytes.addAll(chunk);}
      // 正文读完才允许还池；没读完的连接一律拆掉（见 finally）。
      drained=true;
      final Map<String,dynamic> parsed;
      try {parsed=object(jsonDecode(utf8.decode(bytes)));}catch(_){throw const CoreError('ProtocolViolation');}
      return parsed;
    } on CoreError {token.check();rethrow;}
    on HandshakeException {throw const CoreError('TLSRejected');}
    on SocketException {token.check();throw const CoreError('NetworkFailure');}
    catch(_) {token.check();throw const CoreError('NetworkFailure');}
    // 不再关整个 client：池要留给下一个请求。只把这一次没读完的请求拆掉。
    finally {token.listeners.remove(abort);if(!drained)request?.abort();}
  }
}
