import 'dart:js_interop';

@JS('navigator.userAgent')
external String? browserUserAgent;

/// Chromium 系浏览器列表，与后端 lib/image_variant.go 的 isChromiumUA 保持一致。
const List<String> _chromiumTokens = <String>[
  'chrome/',
  'crios/',
  'chromium/',
  'edg/',
  'edga/',
  'edgios/',
  'opr/',
  'opios/',
];

/// Firefox 即使在某些情况下携带 Chromium 特征，也不属于目标范围。
const List<String> _firefoxTokens = <String>[
  'firefox/',
  'fxios/',
];

String _readUserAgent() {
  try {
    return browserUserAgent ?? '';
  } catch (_) {
    return '';
  }
}

/// Chromium 系浏览器直接请求同 hash 的 WebP 变体。
///
/// 静态 AVIF 在 Chrome 下会因 Flutter 的 preferAnimation 行为解码失败
/// （flutter/flutter#160600）；WebP 由 <img> 原生解码，且请求类型与返回
/// 类型一致时可命中服务端的 immutable 缓存。
bool preferWebPImageUrl() {
  final ua = _readUserAgent().toLowerCase();
  if (ua.isEmpty) return false;

  for (final token in _firefoxTokens) {
    if (ua.contains(token)) return false;
  }
  for (final token in _chromiumTokens) {
    if (ua.contains(token)) return true;
  }
  return false;
}
