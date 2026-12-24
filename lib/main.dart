import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:device_info_plus/device_info_plus.dart';

void main() {
  runApp(const SuperdescargaApp());
}

class SuperdescargaApp extends StatelessWidget {
  const SuperdescargaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Superdescarga Android',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A192F),
        primaryColor: const Color(0xFFFFD600),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFFD600),
          secondary: Color(0xFF172A45),
          surface: Color(0xFF112240),
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class DownloadSlot {
  String url;
  String name;
  double progress;
  String status;
  bool active;
  String? savedPath;

  DownloadSlot({
    this.url = '',
    this.name = 'Ranura vacía',
    this.progress = 0.0,
    this.status = 'En espera',
    this.active = false,
    this.savedPath,
  });
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const Color navyDark = Color(0xFF0A192F);
  static const Color navyCard = Color(0xFF112240);
  static const Color navyLight = Color(0xFF1D3557);
  static const Color accentYellow = Color(0xFFFFD600);

  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _dlCodeController = TextEditingController();

  final List<DownloadSlot> _slots = [
    DownloadSlot(),
    DownloadSlot(),
    DownloadSlot(),
  ];

  bool _dlBuscando = false;
  String _dlEstado = 'Listo.';
  double _dlProgress = 0.0;
  String _dlMensajePantallita =
      'Escribe un código de hasta 12 caracteres de AFTVnews y pulsa "Ir / Buscar" o "Usar Navegador".';
  List<String> _dlEnlacesDetectados = [];

  List<Map<String, String>> _dlLista10 = [];
  List<Map<String, String>> _historial = [];

  int _tabIndex = 0;
  final Dio _dio = Dio();

  @override
  void initState() {
    super.initState();
    _cargarDatos();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _dlCodeController.dispose();
    super.dispose();
  }

  Future<void> _cargarDatos() async {
    final prefs = await SharedPreferences.getInstance();
    final listaStr = prefs.getString('dl_lista10');
    final histStr = prefs.getString('dl_historial');

    if (listaStr != null) {
      final decoded = jsonDecode(listaStr) as List<dynamic>;
      setState(() {
        _dlLista10 = decoded
            .map((e) => Map<String, String>.from(e as Map))
            .toList();
      });
    }

    if (histStr != null) {
      final decoded = jsonDecode(histStr) as List<dynamic>;
      setState(() {
        _historial = decoded
            .map((e) => Map<String, String>.from(e as Map))
            .toList();
      });
    }
  }

  Future<void> _guardarDatos() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dl_lista10', jsonEncode(_dlLista10));
    await prefs.setString('dl_historial', jsonEncode(_historial));
  }

  void _mostrarAviso(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: const TextStyle(color: navyDark, fontWeight: FontWeight.bold),
        ),
        backgroundColor: accentYellow,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ========== Solicitud de permisos de almacenamiento ==========
  Future<bool> _solicitarPermisoAlmacenamiento() async {
    if (!Platform.isAndroid) return true;

    final androidInfo = await DeviceInfoPlugin().androidInfo;
    final sdkInt = androidInfo.version.sdkInt;

    if (sdkInt >= 33) {
      // Android 13+ no necesita permiso de almacenamiento para escribir en Downloads
      return true;
    } else if (sdkInt >= 29) {
      // Android 10-12 usa scoped storage, escribir en Downloads no necesita permiso
      return true;
    } else {
      // Android 9 y anteriores necesitan WRITE_EXTERNAL_STORAGE
      final status = await Permission.storage.request();
      return status.isGranted;
    }
  }

  // ========== Obtener directorio de descargas ==========
  Future<String> _obtenerDirectorioDescargas() async {
    if (Platform.isAndroid) {
      final dirs = await getExternalStorageDirectories(
        type: StorageDirectory.downloads,
      );
      if (dirs != null && dirs.isNotEmpty && await dirs.first.exists()) {
        return dirs.first.path;
      }
      // Fallback: usar directorio de la app
      final appDir = await getApplicationDocumentsDirectory();
      return appDir.path;
    } else {
      final dir = await getDownloadsDirectory();
      return dir?.path ?? (await getApplicationDocumentsDirectory()).path;
    }
  }

  // ========== Descarga real de archivos ==========
  Future<void> _descargarArchivo(String url, String nombreSugerido, int slotIndex) async {
    final tienePermiso = await _solicitarPermisoAlmacenamiento();
    if (!tienePermiso) {
      _mostrarAviso('Se necesita permiso de almacenamiento para descargar.');
      return;
    }

    String nombreArchivo = nombreSugerido;
    if (nombreArchivo.isEmpty || !nombreArchivo.contains('.')) {
      final uri = Uri.tryParse(url);
      final pathSegments = uri?.pathSegments ?? [];
      nombreArchivo = pathSegments.isNotEmpty
          ? pathSegments.last
          : 'archivo_${DateTime.now().millisecondsSinceEpoch}';
    }

    try {
      final dirPath = await _obtenerDirectorioDescargas();
      final savePath = '$dirPath/$nombreArchivo';

      setState(() {
        _slots[slotIndex].status = 'Descargando...';
        _slots[slotIndex].progress = 0.0;
      });

      await _dio.download(
        url,
        savePath,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            setState(() {
              _slots[slotIndex].progress = received / total;
              _slots[slotIndex].status =
                  'Descargando ${(received / total * 100).toStringAsFixed(0)}%';
            });
          }
        },
      );

      setState(() {
        _slots[slotIndex].progress = 1.0;
        _slots[slotIndex].status = 'Descargado: $nombreArchivo';
        _slots[slotIndex].savedPath = savePath;
      });

      setState(() {
        _historial.insert(0, {
          'url': url,
          'date': DateTime.now().toString().substring(0, 16),
          'name': nombreArchivo,
        });
        if (_historial.length > 50) {
          _historial = _historial.sublist(0, 50);
        }
      });
      _guardarDatos();
      _mostrarAviso('Descargado: $nombreArchivo');
    } catch (e) {
      setState(() {
        _slots[slotIndex].status = 'Error: ${e.toString().substring(0, 50)}';
      });
      _mostrarAviso('Error al descargar. Verifica el enlace.');
    }
  }

  // ========== Agregar a lista de espera ==========
  void _agregarALista10(String url, {String nombre = ''}) {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) {
      _mostrarAviso('Ingresa una URL válida.');
      return;
    }
    if (_dlLista10.length >= 10) {
      _mostrarAviso('La lista de espera ya tiene las 10 ranuras llenas.');
      return;
    }
    if (_dlLista10.any((item) => item['url'] == cleanUrl)) {
      _mostrarAviso('Ese enlace ya está en la lista de espera.');
      return;
    }

    String titulo = nombre;
    if (titulo.isEmpty) {
      final segments = Uri.tryParse(cleanUrl)?.pathSegments ?? [];
      titulo = segments.isNotEmpty ? segments.last : 'Archivo';
    }

    setState(() {
      _dlLista10.add({
        'name': titulo.isEmpty ? 'Archivo' : titulo,
        'url': cleanUrl,
        'date': DateTime.now().toString().substring(0, 16),
      });
      _urlController.clear();
    });
    _guardarDatos();
    _mostrarAviso('Agregado a la lista de espera (${_dlLista10.length}/10).');
  }

  void _eliminarDeLista10(int index) {
    setState(() {
      _dlLista10.removeAt(index);
    });
    _guardarDatos();
  }

  // ========== Enviar a ranura y descargar ==========
  void _enviarARanura(int listaIndex) {
    final slotLibre = _slots.indexWhere((s) => !s.active);
    if (slotLibre == -1) {
      _mostrarAviso('Las 3 ranuras de descarga están ocupadas.');
      return;
    }

    final item = _dlLista10[listaIndex];
    final url = item['url'] ?? '';
    final name = item['name'] ?? 'Archivo';

    setState(() {
      _slots[slotLibre] = DownloadSlot(
        url: url,
        name: name,
        progress: 0.0,
        status: 'Iniciando descarga...',
        active: true,
      );
      _dlLista10.removeAt(listaIndex);
    });
    _guardarDatos();

    // Descarga real
    _descargarArchivo(url, name, slotLibre);
  }

  Future<void> _abrirEnNavegador(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) return;
    final uri = Uri.tryParse(clean.startsWith('http') ? clean : 'https://$clean');
    if (uri == null) {
      _mostrarAviso('Enlace no válido.');
      return;
    }
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      _mostrarAviso('No se pudo abrir el enlace.');
    }
  }

  Future<void> _pegarDesdePortapapeles(TextEditingController ctrl) async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      setState(() {
        ctrl.text = data.text!.trim();
      });
      _mostrarAviso('Enlace pegado desde el portapapeles.');
    }
  }

  // ========== Resolver código Downloader ==========
  Future<void> _resolverCodigoDownloader() async {
    final codigo = _dlCodeController.text.trim();
    if (codigo.isEmpty) {
      _mostrarAviso('Escribe un código o enlace primero.');
      return;
    }

    final url = codigo.startsWith('http')
        ? codigo
        : 'https://go.aftvnews.com/$codigo';

    setState(() {
      _dlBuscando = true;
      _dlEstado = 'Buscando en $url...';
      _dlProgress = 0.3;
      _dlEnlacesDetectados = [];
      _dlMensajePantallita = 'Consultando servidor, espera un momento...';
    });

    try {
      final resp = await http.get(
        Uri.parse(url),
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
        },
      ).timeout(const Duration(seconds: 25));

      final finalUrl = resp.request?.url.toString() ?? url;
      final html = resp.body;

      final reg = RegExp(r'href=["\'](https?://[^"\']+)["\']', caseSensitive: false);
      final exts = [
        '.apk', '.xapk', '.mp4', '.mkv', '.avi', '.mov', '.webm',
        '.zip', '.rar', '.7z', '.pdf', '.mp3',
      ];

      final filtrados = <String>[];
      for (final match in reg.allMatches(html)) {
        final link = match.group(1) ?? '';
        final lower = link.toLowerCase();
        if (exts.any((ext) => lower.contains(ext))) {
          if (!filtrados.contains(link)) {
            filtrados.add(link);
          }
        }
      }

      setState(() {
        _dlBuscando = false;
        _dlProgress = 1.0;
        _dlEnlacesDetectados = filtrados;
        if (filtrados.isNotEmpty) {
          _dlEstado = 'Encontrados ${filtrados.length} enlace(s) directo(s).';
          _dlMensajePantallita = 'Destino: $finalUrl';
        } else {
          _dlEstado = 'Sin enlaces directos detectados.';
          _dlMensajePantallita = 'Puedes abrir "$finalUrl" con "Usar Navegador".';
        }
      });
    } catch (e) {
      setState(() {
        _dlBuscando = false;
        _dlProgress = 0.0;
        _dlEstado = 'Error al conectar.';
        _dlMensajePantallita = 'No se pudo consultar el código. Prueba con "Usar Navegador".';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildDescargasTab(),
      _buildDownloaderTab(),
      _buildHistorialTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: navyDark,
        title: const Row(
          children: [
            Icon(Icons.download_for_offline, color: accentYellow, size: 28),
            SizedBox(width: 8),
            Text(
              'SUPERDESCARGA',
              style: TextStyle(
                color: accentYellow,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
        elevation: 2,
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tabIndex,
        backgroundColor: navyCard,
        selectedItemColor: accentYellow,
        unselectedItemColor: Colors.white60,
        onTap: (i) => setState(() => _tabIndex = i),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.queue),
            label: 'Cola (3) / Espera (10)',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.pin),
            label: 'Downloader',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.history),
            label: 'Historial',
          ),
        ],
      ),
    );
  }

  Widget _buildDescargasTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: navyCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accentYellow.withOpacity(0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _urlController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Pega aquí el enlace de descarga...',
                  hintStyle: const TextStyle(color: Colors.white54),
                  filled: true,
                  fillColor: navyDark,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.paste, color: accentYellow),
                    onPressed: () => _pegarDesdePortapapeles(_urlController),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentYellow,
                        foregroundColor: navyDark,
                      ),
                      onPressed: () => _agregarALista10(_urlController.text),
                      icon: const Icon(Icons.add),
                      label: const Text(
                        'A lista de espera',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: navyLight,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _abrirEnNavegador(_urlController.text),
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('Abrir'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'COLA DE DESCARGAS (3 RANURAS)',
          style: TextStyle(color: accentYellow, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...List.generate(_slots.length, (i) {
          final slot = _slots[i];
          return Card(
            color: navyCard,
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: slot.active ? accentYellow : navyLight,
                child: Text(
                  '${i + 1}',
                  style: TextStyle(
                    color: slot.active ? navyDark : Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              title: Text(
                slot.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    slot.status,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  if (slot.active && slot.progress > 0 && slot.progress < 1)
                    LinearProgressIndicator(
                      value: slot.progress,
                      color: accentYellow,
                      backgroundColor: navyDark,
                    ),
                ],
              ),
              trailing: slot.active
                  ? IconButton(
                      icon: const Icon(Icons.close, color: Colors.redAccent),
                      onPressed: () => setState(() => _slots[i] = DownloadSlot()),
                    )
                  : null,
            ),
          );
        }),
        const SizedBox(height: 18),
        Text(
          'LISTA DE ESPERA (${_dlLista10.length}/10 RANURAS)',
          style: const TextStyle(color: accentYellow, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (_dlLista10.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'No hay enlaces en espera. Agrega hasta 10 arriba.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54),
            ),
          )
        else
          ...List.generate(_dlLista10.length, (i) {
            final item = _dlLista10[i];
            return Card(
              color: navyCard,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(
                  item['name'] ?? 'Archivo',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  item['url'] ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.download, color: accentYellow),
                      tooltip: 'Descargar ahora',
                      onPressed: () => _enviarARanura(i),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                      tooltip: 'Quitar',
                      onPressed: () => _eliminarDeLista10(i),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildDownloaderTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: navyCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accentYellow.withOpacity(0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'RESOLVER CÓDIGO DOWNLOADER (AFTVnews)',
                style: TextStyle(color: accentYellow, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _dlCodeController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Ej: 28907 o URL completa',
                  hintStyle: const TextStyle(color: Colors.white54),
                  filled: true,
                  fillColor: navyDark,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.paste, color: accentYellow),
                    onPressed: () => _pegarDesdePortapapeles(_dlCodeController),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentYellow,
                        foregroundColor: navyDark,
                      ),
                      onPressed: _dlBuscando ? null : _resolverCodigoDownloader,
                      icon: const Icon(Icons.search),
                      label: const Text(
                        'Ir / Buscar',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: navyLight,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      final c = _dlCodeController.text.trim();
                      if (c.isEmpty) return;
                      final u = c.startsWith('http')
                          ? c
                          : 'https://go.aftvnews.com/$c';
                      _abrirEnNavegador(u);
                    },
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('Usar Navegador'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: _dlBuscando ? null : _dlProgress,
                color: accentYellow,
                backgroundColor: navyDark,
              ),
              const SizedBox(height: 8),
              Text(
                _dlEstado,
                style: const TextStyle(color: accentYellow, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                _dlMensajePantallita,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_dlEnlacesDetectados.isNotEmpty) ...[
          const Text(
            'ENLACES DIRECTOS ENCONTRADOS',
            style: TextStyle(color: accentYellow, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          ..._dlEnlacesDetectados.map((link) {
            return Card(
              color: navyCard,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(
                  link,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                subtitle: const Text(
                  'Enlace directo detectado',
                  style: TextStyle(color: Colors.white60, fontSize: 11),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.download, color: accentYellow),
                      tooltip: 'Descargar ahora',
                      onPressed: () {
                        final slotLibre = _slots.indexWhere((s) => !s.active);
                        if (slotLibre == -1) {
                          _mostrarAviso('Las 3 ranuras están ocupadas.');
                          return;
                        }
                        final name = Uri.tryParse(link)?.pathSegments.last ?? 'archivo';
                        setState(() {
                          _slots[slotLibre] = DownloadSlot(
                            url: link,
                            name: name,
                            status: 'Iniciando descarga...',
                            active: true,
                          );
                        });
                        _descargarArchivo(link, name, slotLibre);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.open_in_new, color: accentYellow),
                      tooltip: 'Abrir en navegador',
                      onPressed: () => _abrirEnNavegador(link),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildHistorialTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'HISTORIAL DE DESCARGAS',
              style: TextStyle(color: accentYellow, fontWeight: FontWeight.bold),
            ),
            if (_historial.isNotEmpty)
              TextButton.icon(
                onPressed: () {
                  setState(() => _historial.clear());
                  _guardarDatos();
                },
                icon: const Icon(Icons.delete_sweep, color: Colors.redAccent),
                label: const Text(
                  'Limpiar',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_historial.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Aún no has descargado ningún archivo.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54),
            ),
          )
        else
          ..._historial.map((item) {
            return Card(
              color: navyCard,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.link, color: accentYellow),
                title: Text(
                  item['name'] ?? item['url'] ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                subtitle: Text(
                  item['date'] ?? '',
                  style: const TextStyle(color: Colors.white60, fontSize: 11),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.open_in_new, color: accentYellow),
                  onPressed: () => _abrirEnNavegador(item['url'] ?? ''),
                ),
              ),
            );
          }),
      ],
    );
  }
}
