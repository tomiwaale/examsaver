// Stub for dart:io types used on web (where dart:io is unavailable).
// Provides just enough surface area to satisfy the compiler;
// runtime calls should be guarded with kIsWeb before reaching these.

class File {
  final String path;
  const File(this.path);
  Future<List<int>> readAsBytes() async => [];
  List<int> readAsBytesSync() => [];
  bool existsSync() => false;
  Future<bool> exists() async => false;
  int lengthSync() => 0;
  Future<File> writeAsString(String contents, {dynamic mode, dynamic encoding, bool flush = false}) async => this;
  Future<File> writeAsBytes(List<int> bytes, {dynamic mode, bool flush = false}) async => this;

  /// Present so the chunked note upload compiles for web. It never runs there:
  /// recording is refused on web (see note_recorder_stub.dart), so there is no
  /// file to slice. Returning an empty handle rather than throwing keeps the
  /// stub's contract — satisfy the compiler, never be reached.
  Future<RandomAccessFile> open({dynamic mode}) async => RandomAccessFile();
}

class RandomAccessFile {
  Future<void> setPosition(int position) async {}
  Future<List<int>> read(int count) async => [];
  Future<void> close() async {}
}

class Platform {
  static bool get isAndroid => false;
  static bool get isIOS => false;
  static bool get isMacOS => false;
  static bool get isWindows => false;
  static bool get isLinux => false;
  static bool get isFuchsia => false;
}
