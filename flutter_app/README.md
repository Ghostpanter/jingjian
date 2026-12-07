# 静笺 Flutter（1.8.6）

原生客户端：文章（编辑 / 阅读 / 朗读）与电子书（阅读 / 朗读）、同步、书架、图谱、图床、博客、导出。

## 平台

- Android（正式签名 APK，`minSdk 28`）
- Linux / Web（随 Release 发布）
- Windows / macOS 工程目录已启用，本仓库暂不提供官方安装包

## 开发

```bash
flutter pub get
flutter test
flutter run -d android
flutter build apk --release
```

签名：`/workspace/secrets/jingjian-key.properties`（本地路径，勿提交）。

详见上级 `README.md` 与 GitHub Release 说明。
