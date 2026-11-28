// 根据运行环境决定 manifest 图片的 URL 后缀。
// Web 端通过条件导入读取浏览器 UA，其他平台使用 stub 保持 AVIF。
export 'browser_image_format_stub.dart'
    if (dart.library.js_interop) 'browser_image_format_web.dart';
