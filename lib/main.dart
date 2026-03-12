import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'model/produto.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MainApp());
}

enum ConsultaStatus {
  idle,
  loading,
  success,
  notFound,
  noPrice,
}

class MainApp extends StatefulWidget {
  const MainApp({super.key});

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  static const List<String> filiais = <String>[
    '011001',
    '011020',
    '011021',
    '011070',
  ];

  final FocusNode myFocusNode = FocusNode();
  final TextEditingController myController = TextEditingController();

  final Dio dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
      sendTimeout: const Duration(seconds: 8),
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
    ),
  );

  String filialSelecionada = '011001';
  ConsultaStatus status = ConsultaStatus.idle;
  String codigoDigitado = '';

  Produto produto = Produto(
    descricao: '',
    preco: '',
    desconto: '',
    codBarras: '',
    codInterno: '',
    estoque: '',
  );

  Timer? _hintTimer;
  Timer? _resultResetTimer;
  int _hintIndex = 0;
  bool _scannerPulse = false;

  final List<String> _idleHints = const [
    'Escaneie o código do produto',
    'Aproxime o código de barras do leitor até ouvir o bip',
    'Digite o código do produto e pressione ENTER',
  ];

  @override
  void initState() {
    super.initState();
    _initTerminal();

    myFocusNode.addListener(() {
      if (!myFocusNode.hasFocus) {
        Future.delayed(const Duration(milliseconds: 50), () {
          if (mounted) {
            myFocusNode.requestFocus();
          }
        });
      }
    });

    _hintTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted) return;
      if (status == ConsultaStatus.idle && codigoDigitado.isEmpty) {
        setState(() {
          _hintIndex = (_hintIndex + 1) % _idleHints.length;
        });
      }
    });
  }

  Future<void> _initTerminal() async {
    final filialUrl = _readFilialFromUrl();

    setState(() {
      if (filiais.contains(filialUrl)) {
        filialSelecionada = filialUrl;
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        myFocusNode.requestFocus();
      }
    });
  }

  String _readFilialFromUrl() {
    if (!kIsWeb) return filialSelecionada;

    final uri = Uri.base;
    final filial = uri.queryParameters['filial']?.trim();

    if (filial != null && filiais.contains(filial)) {
      return filial;
    }

    return filialSelecionada;
  }

  String get filialDescricao {
    switch (filialSelecionada) {
      case '011001':
        return 'Hipermercado Coopervap';
      case '011020':
        return 'AgroVeterinária Coopervap';
      case '011021':
        return 'AgroVeterinária BR-040 Coopervap';
      case '011070':
        return 'Farmácia Coopervap';
      default:
        return 'Filial não identificada';
    }
  }

  void _clearProduto() {
    produto = Produto(
      descricao: '',
      preco: '',
      desconto: '',
      codBarras: '',
      codInterno: '',
      estoque: '',
    );
  }

  void _resetToIdle() {
    if (!mounted) return;
    setState(() {
      _clearProduto();
      status = ConsultaStatus.idle;
      _scannerPulse = false;
      codigoDigitado = '';
      myController.clear();
    });
    myFocusNode.requestFocus();
  }

  void _scheduleReset() {
    _resultResetTimer?.cancel();
    _resultResetTimer = Timer(const Duration(seconds: 12), _resetToIdle);
  }

  Future<void> buscaPreco() async {
    final codigo = myController.text.trim();

    if (codigo.isEmpty) {
      _resetToIdle();
      return;
    }

    setState(() {
      status = ConsultaStatus.loading;
      _scannerPulse = true;
      codigoDigitado = codigo;
    });

    final url2 =
        'http://172.16.0.33:9299/rest/WSCONSUL/CFILIAL/$filialSelecionada/CODIGO/$codigo';

    final url =
        'http://172.16.0.222:9090/REST/WSCONSUL/CFILIAL/$filialSelecionada/CODIGO/$codigo';

    final basicAuth =
        'Basic ' + base64Encode(utf8.encode('ti.mercado:02186658'));

    try {
       final response = await dio.get(
        url2,
        options: Options(
          method: 'GET',
          headers: {
            "Authorization": basicAuth,
            "Content-Type": "application/json",
          },
        ),
      );

      final data = response.data;

      final bool ok = response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! <= 299 &&
          data != null &&
          data["descricao"] != null &&
          data["descricao"].toString().trim().isNotEmpty;

      if (!ok) {
        setState(() {
          _clearProduto();
          status = ConsultaStatus.notFound;
        });
        _scheduleReset();
        return;
      }

      final estoque = _extractEstoque(data);
      final preco = _extractString(data["preco"]);
      final precoPromo = _extractString(data["preco_promo"]);

      setState(() {
        produto = Produto(
          descricao: _extractString(data["descricao"]),
          preco: preco,
          desconto: precoPromo,
          codBarras: _extractString(data["codbarras"]),
          codInterno: _extractString(data["codigo"]),
          estoque: estoque,
        );

        status = preco.isEmpty ? ConsultaStatus.noPrice : ConsultaStatus.success;
      });

      _scheduleReset();
    } catch (e) {
      setState(() {
        _clearProduto();
        status = ConsultaStatus.notFound;
      });
      _scheduleReset();
    } finally {
      if (mounted) {
        setState(() {
          _scannerPulse = false;
          myController.clear();
        });
        myFocusNode.requestFocus();
      }
    }
  }

  String _extractString(dynamic value) {
    if (value == null) return '';
    return value.toString().trim();
  }

  String _extractEstoque(dynamic data) {
    try {
      return data["estoque"]
          .toString();
    } catch (_) {
      return '';
    }
  }

  double? _parsePreco(String valor) {
    try {
      final normalized =
          valor.replaceAll('R\$', '').trim().replaceAll(',', '.');
      if (normalized.contains(' ')) {
        final parts = normalized.split(' ');
        return double.tryParse(parts.last);
      }
      return double.tryParse(normalized);
    } catch (_) {
      return null;
    }
  }

  String _precoFormatado(String valor) {
    final preco = _parsePreco(valor);
    if (preco == null) return '';
    return 'R\$ ${preco.toStringAsFixed(2).replaceAll('.', ',')}';
  }

  String _textoScanner() {
    if (codigoDigitado.isNotEmpty) {
      return codigoDigitado;
    }
    return 'Escaneie ou digite o código do produto';
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _resultResetTimer?.cancel();
    myFocusNode.dispose();
    myController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Consulta de Preço',
      theme: ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF3F5F7),
        fontFamily: 'Arial',
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F5C3D)),
      ),
      home: GestureDetector(
        onTap: () => myFocusNode.requestFocus(),
        child: Scaffold(
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 1100;

                return Column(
                  children: [
                    _buildHeader(),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                        child: isNarrow
                            ? Column(
                                children: [
                                  Expanded(child: _buildMainPanel()),
                                  const SizedBox(height: 20),
                                  SizedBox(
                                    height: 220,
                                    child: _buildSidePanel(),
                                  ),
                                ],
                              )
                            : Row(
                                children: [
                                  Expanded(
                                    flex: 72,
                                    child: _buildMainPanel(),
                                  ),
                                  const SizedBox(width: 20),
                                  Expanded(
                                    flex: 28,
                                    child: _buildSidePanel(),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    _buildFooter(),
                    PositionedInput(
                      focusNode: myFocusNode,
                      controller: myController,
                      onChanged: (value) {
                        if (!mounted) return;
                        setState(() {
                          codigoDigitado = value;
                        });
                      },
                      onSubmitted: (_) => buscaPreco(),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      height: 92,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: Color(0xFF0F5C3D),
        boxShadow: [
          BoxShadow(
            blurRadius: 8,
            color: Color.fromRGBO(0, 0, 0, 0.10),
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Image.asset(
              'assets/images/logoCoop.png',
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.storefront_outlined,
                size: 34,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 16),
          const Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'COOPERVAP',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Consulta de preço',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white24),
            ),
            child: const Row(
              children: [
                Icon(Icons.qr_code_scanner, color: Colors.white, size: 24),
                SizedBox(width: 8),
                Text(
                  'Aproxime o código do leitor',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainPanel() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            blurRadius: 18,
            color: Color.fromRGBO(0, 0, 0, 0.07),
            offset: Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          _buildScannerBox(),
          const SizedBox(height: 18),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: _buildStatusContent(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScannerBox() {
    final Color borderColor;
    final Color bgColor;
    final IconData icon;

    switch (status) {
      case ConsultaStatus.loading:
        borderColor = const Color(0xFF1976D2);
        bgColor = const Color(0xFFEAF3FF);
        icon = Icons.sync;
        break;
      case ConsultaStatus.success:
        borderColor = const Color(0xFF2E7D32);
        bgColor = const Color(0xFFEAF6EC);
        icon = Icons.check_circle_outline;
        break;
      case ConsultaStatus.notFound:
      case ConsultaStatus.noPrice:
        borderColor = const Color(0xFFC62828);
        bgColor = const Color(0xFFFFF1F1);
        icon = Icons.warning_amber_rounded;
        break;
      case ConsultaStatus.idle:
        borderColor = const Color(0xFF0F5C3D);
        bgColor = const Color(0xFFF2F8F5);
        icon = Icons.qr_code_scanner;
        break;
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      height: 110,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _scannerPulse ? borderColor.withOpacity(0.65) : borderColor,
          width: 3,
        ),
        boxShadow: [
          BoxShadow(
            color: borderColor.withOpacity(0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor.withOpacity(0.20)),
            ),
            child: Icon(icon, size: 30, color: borderColor),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Container(
              height: 62,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: borderColor.withOpacity(0.25),
                  width: 1.5,
                ),
              ),
              child: Text(
                _textoScanner(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: codigoDigitado.isNotEmpty ? 30 : 24,
                  fontWeight: FontWeight.w700,
                  color: codigoDigitado.isNotEmpty
                      ? const Color(0xFF111827)
                      : const Color(0xFF6B7280),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          SizedBox(
            width: 120,
            child: Text(
              status == ConsultaStatus.loading ? 'BUSCANDO...' : '',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: borderColor,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusContent() {
    switch (status) {
      case ConsultaStatus.loading:
        return const Center(
          key: ValueKey('loading'),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 62,
                height: 62,
                child: CircularProgressIndicator(
                  strokeWidth: 5,
                  color: Color(0xFF0F5C3D),
                ),
              ),
              SizedBox(height: 18),
              Text(
                'Consultando produto...',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF111827),
                ),
              ),
            ],
          ),
        );

      case ConsultaStatus.notFound:
        return _buildMessageState(
          key: const ValueKey('notFound'),
          icon: Icons.search_off_rounded,
          iconColor: const Color(0xFFC62828),
          title: 'Produto não encontrado',
          subtitle: 'Verifique o código e tente novamente\nou procure um atendente.',
        );

      case ConsultaStatus.noPrice:
        return _buildProdutoLayout(precoIndisponivel: true);

      case ConsultaStatus.success:
        return _buildProdutoLayout(precoIndisponivel: false);

      case ConsultaStatus.idle:
        return _buildMessageState(
          key: const ValueKey('idle'),
          icon: Icons.qr_code_scanner_rounded,
          iconColor: const Color(0xFF0F5C3D),
          title: 'Consulta rápida de preços',
          subtitle: _idleHints[_hintIndex],
        );
    }
  }

  Widget _buildMessageState({
    required Key key,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
  }) {
    return Center(
      key: key,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 76, color: iconColor),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 46,
                fontWeight: FontWeight.w900,
                color: Color(0xFF111827),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                height: 1.35,
                fontWeight: FontWeight.w700,
                color: Color(0xFF4B5563),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProdutoLayout({required bool precoIndisponivel}) {
    return Column(
      key: const ValueKey('produto'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFEAF6EC),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'PRODUTO ENCONTRADO',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: Color(0xFF2E7D32),
              letterSpacing: 0.7,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          produto.descricao,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 40,
            height: 1.1,
            fontWeight: FontWeight.w900,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: _buildInfoCard(
                label: 'Código de barras',
                value: produto.codBarras.isEmpty ? '-' : produto.codBarras,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildInfoCard(
                label: 'Código interno',
                value: produto.codInterno.isEmpty ? '-' : produto.codInterno,
              ),
            ),
            if (filialSelecionada != '011001') ...[
              const SizedBox(width: 14),
              Expanded(
                child: _buildInfoCard(
                  label: 'Estoque',
                  value: produto.estoque.isEmpty ? '-' : produto.estoque,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
            decoration: BoxDecoration(
              color: precoIndisponivel
                  ? const Color(0xFFFFF3F3)
                  : const Color(0xFFFFF8F0),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: precoIndisponivel
                    ? const Color(0xFFE57373)
                    : const Color(0xFFFFCC80),
              ),
            ),
            child: precoIndisponivel
                ? const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Preço indisponível',
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFC62828),
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Procure um responsável para mais informações.',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF7F1D1D),
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        'Preço',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _precoFormatado(produto.preco),
                            style: const TextStyle(
                              fontSize: 120,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFC62828),
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoCard({
    required String label,
    required String value,
  }) {
    return Container(
      height: 100,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: Color(0xFF6B7280),
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111827),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidePanel() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0F5C3D),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            blurRadius: 18,
            color: Color.fromRGBO(0, 0, 0, 0.07),
            offset: Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.store_mall_directory_outlined,
            color: Colors.white,
            size: 40,
          ),
          const SizedBox(height: 16),
          Text(
            filialDescricao,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 30,
              height: 1.1,
              color: Colors.white,
              fontWeight: FontWeight.w900,
            ),
          ),
          const Spacer(),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.10),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white24),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.tips_and_updates_outlined,
                        color: Colors.white, size: 22),
                    SizedBox(width: 8),
                    Text(
                      'Dicas de uso',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 10),
                Text(
                  '• Digite o código e pressione ENTER\n'
                  '• Aproxime o código do leitor\n'
                  '• Aguarde o bip de confirmação\n'
                  '• O resultado aparecerá automaticamente',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter() {
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: Color(0xFFE5E7EB)),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline,
            color: Color(0xFF6B7280),
            size: 20,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                color: Color(0xFF4B5563),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            filialDescricao,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              color: Color(0xFF0F5C3D),
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class PositionedInput extends StatelessWidget {
  final FocusNode focusNode;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  const PositionedInput({
    super.key,
    required this.focusNode,
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: 0.01,
      child: SizedBox(
        width: 1,
        height: 1,
        child: TextField(
          autofocus: true,
          focusNode: focusNode,
          controller: controller,
          textInputAction: TextInputAction.done,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
      ),
    );
  }
}