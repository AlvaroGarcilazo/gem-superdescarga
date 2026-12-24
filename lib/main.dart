import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  runApp(const SuperdescargaApp());
}

// --- FILTRO GLOBAL ANTI-ANUNCIOS ---
const List<String> kBlockedAdDomains = [
  'doubleclick',
  'googlesyndication',
  'googleadservices',
  'popads',
  'popcash',
  'adserver',
  'adservice',
  'adnxs',
  'advertising',
  'taboola',
  'outbrain',
  'mgid',
  'propellerads',
  'exoclick',
  'juicyads',
  'trafficjunky',
  'onclickads',
  'adsterra',
  'hilltopads',
  'clickadu',
  'pushwelcome',
  'monetag',
];

const List<String> kAdKeywords = [
  'ads',
  'banner',
  'promo',
  'doubleclick',
  'popunder',
  'popads',
  'adserver',
  'adclick',
  'sponsor',
  'tracker',
];

const List<String> kDownloadableExts = [
  '.mp4',
  '.mkv',
  '.webm',
  '.mov',
  '.avi',
  '.m3u8',
  '.apk',
  '.xapk',
  '.zip',
  '.rar',
  '.7z',
  '.pdf',
  '.mp3',
  '.wav',
  '.m4a',
];

bool esUrlPublicidad(String url) {
  final low = url.toLowerCase();
  for (final dom in kBlockedAdDomains) {
    if (low.contains(dom)) return true;
  }
  return false;
}

bool tienePalabraPublicidad(String url) {
  final low = url.toLowerCase();
  for (final kw in kAdKeywords) {
    if (low.contains(kw)) return true;
  }
  return esUrlPublicidad(url);
}

bool esUrlArchivoDirecto(String url) {
  if (url.isEmpty || tienePalabraPublicidad(url)) return false;
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  return kDownloadableExts.any((ext) => path.endsWith(ext));
}

class SuperdescargaApp extends StatelessWidget {
  const SuperdescargaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SUPERDESCARGA (ANDROID)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: false,
        scaffoldBackgroundColor: const Color(0xFFFFFFFF),
        fontFamily: 'Roboto',
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // Paleta fiel a android apk.jpeg / Superdescarga PC
  static const Color bgHeader = Color(0xFF0A1C5E);
  static const Color gridLine = Color(0xFF1E3A9A);
  static const Color colorBlue = Color(0xFF162C88);
  static const Color colorRed = Color(0xFFC62828);
  static const Color colorGold = Color(0xFFFFD600);
  static const Color colorGreen = Color(0xFF1B8E3E);
  static const Color colorGreenBright = Color(0xFF00E676);
  static const Color colorCyan = Color(0xFF38BDF8);
  static const Color bgPanel = Color(0xFFEFF4FF);

  int _tabIndex = 0; // 0:Descargas, 1:Historial, 2:Espera, 3:Downloader, 4:Manual, 5:Contactanos

  // Estado Fast Test
  bool _probandoVelocidad = false;
  String _mbpsTexto = '-- Mb/seg';

  // Estado Descargas (3 ranuras)
  final List<TextEditingController> _colaCtrl =
      List.generate(3, (_) => TextEditingController());
  String _destino = 'Descargas'; // 'Descargas' | 'Videos'
  bool _autoEspera = false;

  // Estado Progreso y Rombo
  bool _descargando = false;
  bool _pausado = false;
  bool _detenido = false;
  double _progresoReal = 0.0;
  double _progresoMostrado = 0.0;
  String _pesoActual = '--';
  bool _romboOptimo = false;
  String _previewTexto = 'Miniatura del video (16:9)\nPega una URL para ver la información';
  CancelToken? _cancelToken;
  Timer? _timer5s;

  // Lista de Espera (5)
  final List<TextEditingController> _esperaCtrl =
      List.generate(5, (_) => TextEditingController());

  // Historial
  List> _historial = [];

  // Código Downloader
  final TextEditingController _dlCodeCtrl = TextEditingController();
  bool _dlBuscando = false;
  String _dlEstado = 'Listo.';
  List<String> _dlEnlaces = [];

  @override
  void initState() {
    super.initState();
    _cargarDatos();
    _timer5s = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      if (_descargando && !_pausado) {
        setState(() {
          _progresoMostrado = _progresoReal;
        });
      }
    });
  }

  @override
  void dispose() {
    _timer5s?.cancel();
    for (final c in _colaCtrl) {
      c.dispose();
    }
    for (final c in _esperaCtrl) {
      c.dispose();
    }
    _dlCodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargarDatos() async {
    final prefs = await SharedPreferences.getInstance();
    final histStr = prefs.getString('sd_historial');
    if (histStr != null) {
      final list = jsonDecode(histStr) as List<dynamic>;
      setState(() {
        _historial =
            list.map((e) => Map<String, String>.from(e as Map)).toList();
      });
    }
  }

  Future<void> _guardarHistorial(String url, String nombre, String peso) async {
    final fecha = DateTime.now().toString().substring(0, 10);
    setState(() {
      _historial.insert(0, {
        'url': url,
        'nombre': nombre,
        'peso': peso,
        'fecha': fecha,
      });
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sd_historial', jsonEncode(_historial));
  }

  void _aviso(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: colorBlue,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // --- FAST TEST (5 seg) ---
  Future<void> _lanzarFastTest() async {
    if (_probandoVelocidad) return;
    setState(() {
      _probandoVelocidad = true;
      _mbpsTexto = 'Mid...';
    });
    try {
      final dio = Dio();
      final sw = Stopwatch()..start();
      int totalBytes = 0;
      await dio.get<ResponseBody>(
        'https://speed.cloudflare.com/__down?bytes=5000000',
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 8),
        ),
      ).then((resp) async {
        await for (final chunk in resp.data!.stream) {
          totalBytes += chunk.length;
          if (sw.elapsedMilliseconds >= 5000) break;
        }
      });
      sw.stop();
      final seg = sw.elapsedMilliseconds / 1000.0;
      if (seg > 0 && totalBytes > 0) {
        final mbps = (totalBytes * 8.0) / 1000000.0 / seg;
        setState(() {
          _mbpsTexto = '${mbps.toStringAsFixed(2)} Mb/seg';
          _romboOptimo = mbps >= 1.6;
        });
      } else {
        setState(() => _mbpsTexto = 'Sin red');
      }
    } catch (_) {
      setState(() => _mbpsTexto = 'Error red');
    } finally {
      if (mounted) setState(() => _probandoVelocidad = false);
    }
  }

  Future<void> _pegarEn(TextEditingController ctrl, {bool actualizarPreview = false}) async {
    final data = await Clipboard.getData('text/plain');
    final txt = data?.text?.trim() ?? '';
    if (txt.isEmpty) return;
    setState(() {
      ctrl.text = txt;
      if (actualizarPreview) {
        _previewTexto = 'URL lista:\n$txt';
      }
    });
    _aviso('URL pegada.');
  }

  Future<String> _obtenerCarpetaDestino() async {
    try {
      final base = _destino == 'Videos'
          ? Directory('/storage/emulated/0/Movies')
          : Directory('/storage/emulated/0/Download');
      if (await base.exists()) return base.path;
    } catch (_) {}
    final ext = await getExternalStorageDirectory();
    return ext?.path ?? (await getApplicationDocumentsDirectory()).path;
  }

  // --- DESCARGA REAL CON DIO (O ABRE MININAVEGADOR SI NO ES DIRECTA) ---
  Future<void> _iniciarDescarga({String? urlForzada}) async {
    final url = (urlForzada ?? _colaCtrl[0].text).trim();
    if (url.isEmpty) {
      _aviso('Pega una URL en la ranura 1ra.');
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      _aviso('La URL debe empezar con http:// o https://');
      return;
    }

    // Si NO es archivo directo, abrir el Mininavegador con flecha verde y filtro anti-anuncios
    if (!esUrlArchivoDirecto(url)) {
      _abrirMiniNavegador(url);
      return;
    }

    final uri = Uri.parse(url);
    final rawName = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last
        : 'descarga_${DateTime.now().millisecondsSinceEpoch}.bin';
    final carpeta = await _obtenerCarpetaDestino();
    final destinoPath = '$carpeta/$rawName';

    setState(() {
      _descargando = true;
      _pausado = false;
      _detenido = false;
      _progresoReal = 0.0;
      _progresoMostrado = 0.0;
      _previewTexto = 'Descargando:\n$rawName';
    });

    _cancelToken = CancelToken();
    final dio = Dio();
    try {
      await dio.download(
        url,
        destinoPath,
        cancelToken: _cancelToken,
        onReceiveProgress: (rec, total) {
          if (total > 0) {
            final pct = (rec / total) * 100.0;
            final mb = (total / (1024 * 1024)).toStringAsFixed(1);
            _progresoReal = pct;
            _pesoActual = '$mb MB';
          }
        },
      );

      setState(() {
        _progresoReal = 100.0;
        _progresoMostrado = 100.0;
        _previewTexto = 'Completado:\n$rawName';
        _descargando = false;
      });
      await _guardarHistorial(url, rawName, _pesoActual);
      _aviso('Guardado en $_destino: $rawName');
    } catch (e) {
      if (!_detenido) {
        _aviso('No se pudo bajar directo; abriendo mininavegador...');
        _abrirMiniNavegador(url);
      }
      setState(() {
        _descargando = false;
        _pausado = false;
      });
    }
  }

  void _alternarPausa() {
    if (!_descargando) return;
    setState(() => _pausado = !_pausado);
    _aviso(_pausado ? 'En pausa (visual).' : 'Continuando descarga...');
  }

  void _detenerDescarga() {
    _detenido = true;
    _cancelToken?.cancel('Detenido por el usuario');
    setState(() {
      _descargando = false;
      _pausado = false;
      _progresoReal = 0.0;
      _progresoMostrado = 0.0;
      _pesoActual = '--';
      _previewTexto = 'Miniatura del video (16:9)\nPega una URL para ver la información';
    });
    _aviso('Descarga detenida.');
  }

  void _abrirMiniNavegador(String urlInicial) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MiniBrowserPage(
          initialUrl: urlInicial,
          onDescargarUrl: (fileUrl) {
            Navigator.of(context).pop();
            setState(() => _colaCtrl[0].text = fileUrl);
            _iniciarDescarga(urlForzada: fileUrl);
          },
        ),
      ),
    );
  }

  // --- RESOLVER CÓDIGO DOWNLOADER ---
  Future<void> _buscarCodigoDownloader() async {
    final cod = _dlCodeCtrl.text.trim();
    if (cod.isEmpty) {
      _aviso('Escribe un código de AFTVnews.');
      return;
    }
    final url = cod.startsWith('http') ? cod : 'https://aftv.news/$cod';
    setState(() {
      _dlBuscando = true;
      _dlEstado = 'Consultando $url...';
      _dlEnlaces = [];
    });
    try {
      final resp = await http.get(
        Uri.parse(url),
        headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13)'},
      ).timeout(const Duration(seconds: 25));

      final html = resp.body;
      final reg = RegExp(r'''href=["'](https?://[^"']+)["']''', caseSensitive: false);
      final encontrados = <String>[];
      for (final m in reg.allMatches(html)) {
        final link = m.group(1) ?? '';
        if (!tienePalabraPublicidad(link) &&
            (esUrlArchivoDirecto(link) || link.toLowerCase().contains('mediafire.com/file'))) {
          if (!encontrados.contains(link)) encontrados.add(link);
        }
      }
      setState(() {
        _dlBuscando = false;
        _dlEnlaces = encontrados;
        _dlEstado = encontrados.isNotEmpty
            ? 'Encontrados ${encontrados.length} enlace(s).'
            : 'Sin archivo directo; usa el Mininavegador.';
      });
    } catch (_) {
      setState(() {
        _dlBuscando = false;
        _dlEstado = 'Error al conectar.';
      });
    }
  }

  // --- INTERFAZ ---
  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Scaffold(
        body: Container(
          decoration: BoxDecoration(
            border: Border.all(color: colorRed, width: 3),
          ),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: gridLine, width: 2),
            ),
            child: Column(
              children: [
                _buildHeaderMosaico(),
                _buildTabsDobleFila(),
                Expanded(child: _buildCuerpoTab()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderMosaico() {
    return CustomPaint(
      painter: _MosaicPainter(bgHeader, gridLine),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RichText(
              text: const TextSpan(
                children: [
                  TextSpan(
                    text: 'SUPERDESCARGA (ANDROID) ',
                    style: TextStyle(
                      color: colorGold,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  TextSpan(
                    text: '• Garcilazo de Capitanejo',
                    style: TextStyle(
                      color: colorCyan,
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      const Text(
                        'Wifi Internet',
                        style: TextStyle(
                          color: colorGold,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: Colors.black, width: 1),
                        ),
                        child: const Text(
                          'BONDADOSO DIOS',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.black,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorRed,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                  ),
                  onPressed: _lanzarFastTest,
                  child: const Text(
                    'FAST TEST',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: Colors.black, width: 1),
                    ),
                    child: Text(
                      _mbpsTexto,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabsDobleFila() {
    Widget tabBtn(String label, int idx) {
      final sel = _tabIndex == idx;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tabIndex = idx),
          child: Container(
            margin: const EdgeInsets.only(right: 2, bottom: 2),
            padding: const EdgeInsets.symmetric(vertical: 7),
            color: sel ? colorGold : const Color(0xFFDCE6FF),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: sel ? Colors.black : const Color(0xFF0A1447),
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      color: bgHeader,
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
      child: Column(
        children: [
          Row(children: [
            tabBtn('Descargas (3)', 0),
            tabBtn('Historial', 1),
            tabBtn('Lista de Espera (5)', 2),
          ]),
          Row(children: [
            tabBtn('Codigo Downloader', 3),
            tabBtn('Manual', 4),
            tabBtn('Contáctanos', 5),
          ]),
        ],
      ),
    );
  }

  Widget _buildCuerpoTab() {
    switch (_tabIndex) {
      case 0:
        return _buildTabDescargas();
      case 1:
        return _buildTabHistorial();
      case 2:
        return _buildTabEspera();
      case 3:
        return _buildTabDownloader();
      case 4:
        return _buildTabManual();
      default:
        return _buildTabContactanos();
    }
  }

  Widget _buildTabDescargas() {
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        // Fila superior: Rombo + Círculo + Miniatura 16:9
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Rombo OPTIMO
            Column(
              children: [
                Transform.rotate(
                  angle: 0.785398,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _romboOptimo ? colorGreenBright : const Color(0xFFCBD5E1),
                      border: Border.all(
                        color: _romboOptimo ? const Color(0xFF006428) : const Color(0xFF64748B),
                        width: 3,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _romboOptimo ? colorGold : const Color(0xFFE2E8F0),
                    border: Border.all(color: Colors.black54),
                  ),
                  child: const Text(
                    'OPTIMO',
                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Colors.black87),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 10),
            // Círculo de progreso
            Column(
              children: [
                SizedBox(
                  width: 78,
                  height: 78,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 74,
                        height: 74,
                        child: CircularProgressIndicator(
                          value: (_progresoMostrado / 100.0).clamp(0.0, 1.0),
                          strokeWidth: 9,
                          backgroundColor: colorGold,
                          valueColor: const AlwaysStoppedAnimation<Color>(colorGreen),
                        ),
                      ),
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFDE7),
                          shape: BoxShape.circle,
                          border: Border.all(color: colorGreen, width: 1.5),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${_progresoMostrado.toStringAsFixed(1)}%',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                const Text('Cada 5 seg', style: TextStyle(fontSize: 9, color: Colors.black87)),
              ],
            ),
            const SizedBox(width: 8),
            // Pantallita 16:9
            Expanded(
              child: Container(
                height: 92,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A1447),
                  border: Border.all(
                    color: _descargando ? colorGreenBright : Colors.black,
                    width: 2.5,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  _previewTexto,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        // Auto-enviar a Lista de Espera
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Checkbox(
              value: _autoEspera,
              onChanged: (v) => setState(() => _autoEspera = v ?? false),
              visualDensity: VisualDensity.compact,
            ),
            const Text(
              'Auto-enviar a Lista de Espera',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: colorRed),
            ),
          ],
        ),
        // Cola de Descargas (3)
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: bgPanel,
            border: Border.all(color: Colors.grey.shade500),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cola de Descargas',
                style: TextStyle(color: colorBlue, fontWeight: FontWeight.w900, fontSize: 12),
              ),
              const SizedBox(height: 6),
              for (int i = 0; i < 3; i++) _buildFilaCola(i),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // Destino
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.grey.shade500),
          ),
          child: Row(
            children: [
              const Text(
                'Destino:',
                style: TextStyle(color: colorBlue, fontWeight: FontWeight.w900, fontSize: 12),
              ),
              Radio<String>(
                value: 'Descargas',
                groupValue: _destino,
                onChanged: (v) => setState(() => _destino = v!),
              ),
              const Text('Descargas', style: TextStyle(fontSize: 12)),
              Radio<String>(
                value: 'Videos',
                groupValue: _destino,
                onChanged: (v) => setState(() => _destino = v!),
              ),
              const Text('Videos', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Botones inferiores dorados
        Row(
          children: [
            _buildBotonDorado('DESCARGAR', () => _iniciarDescarga()),
            const SizedBox(width: 6),
            _buildBotonDorado(_pausado ? 'REANUDAR' : 'PAUSA', _alternarPausa),
            const SizedBox(width: 6),
            _buildBotonDorado('STOP', _detenerDescarga),
          ],
        ),
      ],
    );
  }

  Widget _buildFilaCola(int i) {
    final labels = ['1ra:', '2da:', '3ra:'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: i == 0 ? Colors.white : const Color(0xFF0A1447),
              border: Border.all(color: Colors.black),
            ),
            child: i == 0
                ? Text(
                    _pesoActual,
                    style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.black),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(width: 6),
          Text(
            labels[i],
            style: const TextStyle(color: colorBlue, fontWeight: FontWeight.w900, fontSize: 11),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SizedBox(
              height: 30,
              child: TextField(
                controller: _colaCtrl[i],
                style: const TextStyle(fontSize: 11, color: Colors.black),
                decoration: const InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  border: OutlineInputBorder(borderRadius: BorderRadius.zero),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _miniBtn('Pegar', const Color(0xFFDBEAFE), colorBlue,
              () => _pegarEn(_colaCtrl[i], actualizarPreview: i == 0)),
          const SizedBox(width: 3),
          _miniBtn('Borrar', const Color(0xFFFEE2E2), colorRed, () {
            setState(() {
              _colaCtrl[i].clear();
              if (i == 0) _pesoActual = '--';
            });
          }),
        ],
      ),
    );
  }

  Widget _miniBtn(String text, Color bg, Color fg, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: Colors.grey.shade400),
        ),
        child: Text(
          text,
          style: TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildBotonDorado(String texto, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: colorGold,
            border: Border.all(color: Colors.black, width: 2),
          ),
          alignment: Alignment.center,
          child: Text(
            texto,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabHistorial() {
    if (_historial.isEmpty) {
      return const Center(
        child: Text('No hay descargas en el historial.', style: TextStyle(color: Colors.grey)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: _historial.length,
      itemBuilder: (_, i) {
        final item = _historial[i];
        return Card(
          child: ListTile(
            title: Text(item['nombre'] ?? 'Archivo', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            subtitle: Text('${item['fecha'] ?? ''} • ${item['peso'] ?? '--'}', style: const TextStyle(fontSize: 11)),
            trailing: IconButton(
              icon: const Icon(Icons.open_in_browser, color: colorBlue),
              onPressed: () => _abrirMiniNavegador(item['url'] ?? ''),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTabEspera() {
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        const Text(
          'Lista de Espera (5 URLs)',
          style: TextStyle(color: colorBlue, fontWeight: FontWeight.w900, fontSize: 13),
        ),
        const SizedBox(height: 8),
        for (int i = 0; i < 5; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Text('${i + 1}. ', style: const TextStyle(fontWeight: FontWeight.bold, color: colorBlue)),
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      controller: _esperaCtrl[i],
                      style: const TextStyle(fontSize: 11, color: Colors.black),
                      decoration: const InputDecoration(
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: EdgeInsets.symmetric(horizontal: 6),
                        border: OutlineInputBorder(borderRadius: BorderRadius.zero),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _miniBtn('Pegar', const Color(0xFFDBEAFE), colorBlue, () => _pegarEn(_esperaCtrl[i])),
                const SizedBox(width: 4),
                _miniBtn('⬆', colorGreenBright, Colors.black, () {
                  final u = _esperaCtrl[i].text.trim();
                  if (u.isEmpty) return;
                  setState(() {
                    _colaCtrl[0].text = u;
                    _esperaCtrl[i].clear();
                    _tabIndex = 0;
                  });
                }),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTabDownloader() {
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _dlCodeCtrl,
                decoration: const InputDecoration(
                  hintText: 'Código AFTVnews o URL',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 6),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: colorGold, foregroundColor: Colors.black),
              onPressed: _dlBuscando ? null : _buscarCodigoDownloader,
              child: const Text('Ir / Buscar', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(_dlEstado, style: const TextStyle(color: colorBlue, fontWeight: FontWeight.bold, fontSize: 12)),
        const SizedBox(height: 6),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: colorBlue, foregroundColor: Colors.white),
          onPressed: () {
            final c = _dlCodeCtrl.text.trim();
            if (c.isEmpty) return;
            final u = c.startsWith('http') ? c : 'https://aftv.news/$c';
            _abrirMiniNavegador(u);
          },
          icon: const Icon(Icons.public),
          label: const Text('Abrir en Mininavegador (con filtro de anuncios)'),
        ),
        const SizedBox(height: 10),
        for (final link in _dlEnlaces)
          Card(
            child: ListTile(
              title: Text(link, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
              trailing: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: colorGreenBright, foregroundColor: Colors.black),
                onPressed: () => _iniciarDescarga(urlForzada: link),
                child: const Text('Descargar'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTabManual() {
    return const Padding(
      padding: EdgeInsets.all(14),
      child: Text(
        'MANUAL — SUPERDESCARGA (ANDROID)\n\n'
        '• Pega una URL en la ranura 1ra y pulsa DESCARGAR.\n'
        '• Si el archivo es directo (.mp4, .apk, .zip, .pdf, .mp3), se descarga con progreso real en tu carpeta Descargas o Videos.\n'
        '• Si es una página web, se abre el Mininavegador integrado con filtro anti-anuncios. Cuando detecte un archivo válido, se encenderá la flecha verde flotante para bajarlo en 1 toque.',
        style: TextStyle(fontSize: 13, height: 1.45),
      ),
    );
  }

  Widget _buildTabContactanos() {
    return const Padding(
      padding: EdgeInsets.all(14),
      child: Text(
        'AUTOR / DESARROLLADOR:\nProfesor Alvaro Garcilazo\n\n'
        'WHATSAPP:\n+058 0412-9259069\n\n'
        'TELÉFONO:\n+58 0416-4375337\n\n'
        'CANAL DE YOUTUBE:\nEl PROFEGARCI@Shekynam\n\n'
        'CORREO:\nrayeldocto@gmail.com\n\n'
        'UBICACIÓN:\nCapitanejo del estado Barinas, Venezuela',
        style: TextStyle(fontSize: 13, height: 1.45),
      ),
    );
  }
}

// --- MININAVEGADOR INTEGRADO CON FILTRO ANTI-ANUNCIOS Y FLECHA VERDE ---
class MiniBrowserPage extends StatefulWidget {
  final String initialUrl;
  final void Function(String url) onDescargarUrl;

  const MiniBrowserPage({
    super.key,
    required this.initialUrl,
    required this.onDescargarUrl,
  });

  @override
  State<MiniBrowserPage> createState() => _MiniBrowserPageState();
}

class _MiniBrowserPageState extends State<MiniBrowserPage> {
  late final WebViewController _controller;
  String? _urlDetectada;
  String _titulo = 'Mininavegador';
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            setState(() => _cargando = true);
            _evaluarSiEsDescargable(url);
          },
          onPageFinished: (url) async {
            final t = await _controller.getTitle();
            if (!mounted) return;
            setState(() {
              _cargando = false;
              if (t != null && t.isNotEmpty) _titulo = t;
            });
            _evaluarSiEsDescargable(url);
          },
          onNavigationRequest: (request) {
            final url = request.url;
            // Bloqueo básico de dominios de anuncios y redirecciones
            if (esUrlPublicidad(url)) {
              return NavigationDecision.prevent;
            }
            if (esUrlArchivoDirecto(url)) {
              setState(() => _urlDetectada = url);
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.initialUrl));
  }

  void _evaluarSiEsDescargable(String url) {
    // La flecha verde ignora URLs que contengan palabras de publicidad
    if (tienePalabraPublicidad(url)) return;
    if (esUrlArchivoDirecto(url)) {
      setState(() => _urlDetectada = url);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1C5E),
        foregroundColor: Colors.white,
        title: Text(_titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
        actions: [
          IconButton(
            icon: const Icon(Icons.open_in_browser),
            tooltip: 'Abrir fuera',
            onPressed: () async {
              final cur = await _controller.currentUrl();
              if (cur != null) {
                launchUrl(Uri.parse(cur), mode: LaunchMode.externalApplication);
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_cargando)
            const LinearProgressIndicator(color: Color(0xFFFFD600)),
        ],
      ),
      floatingActionButton: _urlDetectada != null
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF00E676),
              foregroundColor: Colors.black,
              icon: const Icon(Icons.arrow_downward, size: 28),
              label: const Text('DESCARGAR', style: TextStyle(fontWeight: FontWeight.w900)),
              onPressed: () => widget.onDescargarUrl(_urlDetectada!),
            )
          : null,
    );
  }
}

class _MosaicPainter extends CustomPainter {
  final Color bg;
  final Color line;
  _MosaicPainter(this.bg, this.line);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), Paint()..color = bg);
    final p = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 38) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (double y = 0; y < size.height; y += 30) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    canvas.drawLine(
      Offset(0, size.height - 2),
      Offset(size.width, size.height - 2),
      Paint()
        ..color = const Color(0xFF38BDF8)
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
