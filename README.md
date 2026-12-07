# 静笺

本地 Markdown 笔记，专注安卓平板写作。没有账号、没有广告。Flutter 跨端：安卓、Linux、网页。

## 文章与电子书

- **文章**：三种模式——**编辑**（改 Markdown）、**阅读**（预览）、**朗读**（系统 TTS，可按语种分段）。顶栏可切换。
- **电子书**（EPUB / MOBI / AZW3 / FB2 等导入的书架）：只有**阅读**和**朗读**，没有编辑器。章节在侧栏书架里按目录排列。

## 功能摘要

- 宽屏：文件夹 / 笔记列表 / 编辑区三栏，侧栏可拖拽收起
- 手机窄屏：笔记列表全宽，文件夹与书架从左上角菜单以抽屉打开；点开笔记进入全屏编辑/阅读（按宽度自动切换，无强制平板开关）
- 公式、Mermaid、双链与图谱、标签、星标、回收站、历史版本
- 同步：自建静笺服务器、WebDAV、本机文件夹、对象存储（OSS/S3 等）
- 图床、博客发布（Git / WordPress / Typecho / Halo / Ghost / 语雀）
- 导出：Markdown、纯文本、HTML、RTF、PDF（安卓/macOS）、EPUB
- 安卓：文件管理器「用其他应用打开」Markdown / TXT / 电子书；分享文字或图片到静笺

## 安装

发布页：[Releases](https://github.com/Ghostpanter/jingjian/releases)

- `jingjian-1.8.6.apk` — 安卓（包名 `com.ghostpanter.jingjian`，可覆盖安装）
- `jingjian-1.8.6-linux-x64.tar.gz` — Linux 桌面
- `jingjian-1.8.6-web.tar.gz` — 网页版（离线 CanvasKit，不解压到需登录的环境即可本地打开）

本机笔记存在应用文档目录下的 `jingjian/`（不是系统「文档」里随便翻的明文文件夹）。需要明文 `.md` 时，在设置里打开「本地文件夹」同步。

同步冲突时可选：用本机、用云端、或两份都保留。

## 开发

需要 [Flutter](https://flutter.dev) stable（本仓库按 3.47 / Dart 3.13）。

```bash
cd flutter_app
flutter pub get
flutter test
flutter run -d android   # 或 linux / chrome
flutter build apk --release
flutter build linux --release
./tool/build_web.sh
```

安卓 `minSdk` 为 28（Android 9+），与 1.7.x 一致，便于 ColorOS 等平板覆盖安装。签名读取本地 `key.properties`（勿提交）。

根目录仍保留旧版 React / Capacitor / Electron 源码作对照，**已不再发货**；请用 `flutter_app/`。

## 许可

MIT。齿轮 → 关于 可查看版本与协议。支持开发：[GitHub Sponsors](https://github.com/sponsors/Ghostpanter)。
