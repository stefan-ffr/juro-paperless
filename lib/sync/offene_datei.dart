import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Eine Datei, die EINMAL geöffnet und gegen das Handle geprüft wurde.
///
/// Gelesen wird über [lesepfad], der auf genau dieses geöffnete Objekt zeigt;
/// ein Austausch des Pfads (Symlink, Umbenennen, verlinkter Elternordner)
/// nach dem Öffnen ändert nichts mehr.
class OffeneDatei {
  OffeneDatei(this.lesepfad, this.echterPfad, this._zu);

  /// Linux/macOS: `/dev/fd/N`; Windows: aufgelöster Pfad bei gesperrtem Handle.
  final String lesepfad;

  /// Tatsächlicher Pfad des geöffneten Objekts (aus dem Handle ermittelt).
  final String echterPfad;
  final void Function() _zu;

  void schliessen() => _zu();
}

/// Öffnet [pfad] ohne Verknüpfungen zu verfolgen und prüft gegen das Handle,
/// dass es eine reguläre Datei ist. null = nicht möglich oder nicht erlaubt.
///
/// - Linux/macOS: `open(O_NOFOLLOW|O_CLOEXEC)` über FFI; echter Pfad aus
///   `/proc/self/fd/N` (Linux) bzw. `fcntl(F_GETPATH)` (macOS); der Typ aus
///   dem Handle (`/dev/fd/N`).
/// - Windows: `CreateFileW` mit Share-Modus «nur Lesen» (niemand kann die Datei
///   während des Kopierens schreiben, löschen oder umbenennen) und
///   `GetFinalPathNameByHandleW` für den echten Pfad.
OffeneDatei? oeffneGeprueft(String pfad) {
  try {
    if (Platform.isWindows) return _windows(pfad);
    if (Platform.isLinux || Platform.isMacOS) return _posix(pfad);
  } catch (_) {
    // Sicher scheitern: lieber nichts hochladen als ungeprüft.
  }
  return null;
}

// --- POSIX ----------------------------------------------------------------

int _oNoFollow() {
  if (Platform.isMacOS) return 0x100;
  final abi = Abi.current();
  return (abi == Abi.linuxArm64 || abi == Abi.linuxArm) ? 0x8000 : 0x20000;
}

int _oCloexec() => Platform.isMacOS ? 0x1000000 : 0x80000;

OffeneDatei? _posix(String pfad) {
  final libc = DynamicLibrary.process();
  final open = libc.lookupFunction<Int32 Function(Pointer<Utf8>, VarArgs<(Int32,)>), int Function(Pointer<Utf8>, int)>('open');
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  final p = pfad.toNativeUtf8();
  final int fd;
  try {
    fd = open(p, _oNoFollow() | _oCloexec()); // O_RDONLY = 0
  } finally {
    malloc.free(p);
  }
  if (fd < 0) return null;
  void zu() => close(fd);
  try {
    final lese = '/dev/fd/$fd';
    // Typ aus dem Handle (O_NOFOLLOW schliesst einen Symlink als letzte
    // Pfadkomponente schon aus).
    if (FileSystemEntity.typeSync(lese) != FileSystemEntityType.file) {
      zu();
      return null;
    }
    final echt = Platform.isLinux ? Link('/proc/self/fd/$fd').targetSync() : _macPfad(libc, fd);
    if (echt == null) {
      zu();
      return null;
    }
    return OffeneDatei(lese, echt.replaceFirst(RegExp(r' \(deleted\)$'), ''), zu);
  } catch (_) {
    zu();
    return null;
  }
}

String? _macPfad(DynamicLibrary libc, int fd) {
  final fcntl = libc.lookupFunction<Int32 Function(Int32, Int32, VarArgs<(Pointer<Uint8>,)>), int Function(int, int, Pointer<Uint8>)>('fcntl');
  final puffer = calloc<Uint8>(1024);
  try {
    if (fcntl(fd, 50, puffer) != 0) return null; // F_GETPATH
    return puffer.cast<Utf8>().toDartString();
  } finally {
    calloc.free(puffer);
  }
}

// --- Windows ----------------------------------------------------------------

OffeneDatei? _windows(String pfad) {
  final k = DynamicLibrary.open('kernel32.dll');
  final createFile = k.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
  final finalPath = k.lookupFunction<Uint32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32), int Function(int, Pointer<Utf16>, int, int)>('GetFinalPathNameByHandleW');
  final closeHandle = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  final p = pfad.toNativeUtf16();
  final int h;
  try {
    // GENERIC_READ, FILE_SHARE_READ (kein Schreiben/Löschen/Umbenennen durch andere), OPEN_EXISTING.
    h = createFile(p, 0x80000000, 0x1, nullptr, 3, 0x80, 0);
  } finally {
    malloc.free(p);
  }
  if (h == -1) return null; // INVALID_HANDLE_VALUE
  void zu() => closeHandle(h);
  final puffer = calloc<Uint16>(4096).cast<Utf16>();
  try {
    final n = finalPath(h, puffer, 4096, 0); // VOLUME_NAME_DOS
    if (n == 0 || n >= 4096) {
      zu();
      return null;
    }
    var echt = puffer.toDartString(length: n);
    if (echt.startsWith(r'\\?\UNC\')) {
      echt = r'\\' + echt.substring(8);
    } else if (echt.startsWith(r'\\?\')) {
      echt = echt.substring(4);
    }
    return OffeneDatei(echt, echt, zu);
  } catch (_) {
    zu();
    return null;
  } finally {
    calloc.free(puffer);
  }
}
