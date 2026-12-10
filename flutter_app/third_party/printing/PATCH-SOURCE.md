# Vendored `printing` 5.15.1 with Android convertHtml fixes

Source: https://github.com/rodrifelix99/dart_pdf (PR https://github.com/DavBfr/dart_pdf/pull/1992,
commit aa6c79b8), not merged upstream as of 2026-12-10. Apache-2.0 (see LICENSE).

Android-only changes vs pub.dev printing 5.15.1:
- PrintingHandler: left margin now divided by 72 like the other margins (was 72x too large).
- PrintingHandler/PrintingJob: keep running HTML jobs and their WebView referenced until the
  conversion answers (GC could collect the detached WebView -> never answered).
- PrintingJob: print resolution 600 dpi -> 72 dpi (WebView scaled margins by 600/72, so A4's
  2 cm margins left no room and Chromium never answered).
- PdfConvert: report onLayoutFailed/onLayoutCancelled/onWriteFailed/onWriteCancelled to Dart;
  close the output descriptor; "No page created" no longer also reports success.

The package's own `dependency_overrides` (monorepo-relative paths) was disabled by renaming it
`_dependency_overrides`, as on pub.dev. Examples/tests removed.
