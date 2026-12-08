import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'package:achados_da_cidade/models/item_model.dart';
import 'package:achados_da_cidade/services/auth_service.dart';
import 'package:achados_da_cidade/services/item_service.dart';

/// Centro padrão do mapa: Atalaia-AL.
const LatLng kAtalaia = LatLng(-9.5036, -36.0125);

class AppRouter {
  static GoRouter createRouter(AuthService authService) {
    return GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WelcomeScreen(),
        ),
        GoRoute(
          path: '/login',
          builder: (context, state) => LoginScreen(
            startInRegisterMode: state.uri.queryParameters['cadastro'] == '1',
          ),
        ),
        GoRoute(
          path: '/home',
          builder: (context, state) => const HomeScreen(),
        ),
        GoRoute(
          path: '/add',
          builder: (context, state) => const AddItemScreen(),
        ),
        GoRoute(
          path: '/meus',
          builder: (context, state) => const MyItemsScreen(),
        ),
        GoRoute(
          path: '/item/:id',
          builder: (context, state) =>
              ItemDetailScreen(itemId: state.pathParameters['id']!),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Utilidades
// ---------------------------------------------------------------------------

String relativeDate(DateTime date) {
  final now = DateTime.now();
  final diff = now.difference(date);
  if (diff.inMinutes < 1) return 'agora mesmo';
  if (diff.inMinutes < 60) return 'há ${diff.inMinutes} min';
  if (diff.inHours < 24) {
    return diff.inHours == 1 ? 'há 1 hora' : 'há ${diff.inHours} horas';
  }
  if (diff.inDays < 7) {
    return diff.inDays == 1 ? 'há 1 dia' : 'há ${diff.inDays} dias';
  }
  return DateFormat('dd/MM/yyyy').format(date);
}

/// Remove acentos e normaliza o texto para comparações tolerantes.
String normalizeText(String text) {
  const accents = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a',
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
    'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
    'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
    'ç': 'c', 'ñ': 'n',
  };
  var result = text.toLowerCase().trim();
  accents.forEach((from, to) {
    result = result.replaceAll(from, to);
  });
  return result.replaceAll(RegExp(r'\s+'), ' ');
}

/// Confere se a resposta combina com o detalhe secreto cadastrado.
bool proofMatches(String answer, String hint) {
  final a = normalizeText(answer);
  final h = normalizeText(hint);
  if (a.isEmpty || h.isEmpty) return false;
  if (a.contains(h) || h.contains(a)) return true;
  final hintWords =
      h.split(' ').where((w) => w.length >= 4).toSet();
  final answerWords = a.split(' ').toSet();
  return hintWords.intersection(answerWords).isNotEmpty;
}

String onlyDigits(String text) => text.replaceAll(RegExp(r'[^0-9]'), '');

/// Formata um telefone brasileiro para exibição:
/// 11 dígitos → (82) 99409-6014; 10 dígitos → (82) 9409-6014.
/// Qualquer outro tamanho é mostrado como está.
String formatPhoneBr(String phone) {
  final digits = onlyDigits(phone);
  if (digits.length == 11) {
    return '(${digits.substring(0, 2)}) '
        '${digits.substring(2, 7)}-${digits.substring(7)}';
  }
  if (digits.length == 10) {
    return '(${digits.substring(0, 2)}) '
        '${digits.substring(2, 6)}-${digits.substring(6)}';
  }
  return phone;
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

Widget itemPhoto(ItemModel item, {double? height, double? width}) {
  return _ItemImage(item: item, height: height, width: width);
}

/// Foto de um registro, com a seguinte prioridade:
/// 1. foto em base64 guardada no Firestore (padrão atual);
/// 2. URL legada (registros antigos do Firebase Storage);
/// 3. caminho local legado (registros muito antigos, só neste aparelho);
/// 4. placeholder, quando não há foto ou ela não pôde ser exibida.
class _ItemImage extends StatelessWidget {
  final ItemModel item;
  final double? height;
  final double? width;

  const _ItemImage({required this.item, this.height, this.width});

  @override
  Widget build(BuildContext context) {
    final base64 = item.imageBase64;
    if (base64 != null && base64.isNotEmpty) {
      try {
        return Image.memory(
          base64Decode(base64),
          height: height,
          width: width,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stack) =>
              _photoPlaceholder(height, width),
        );
      } catch (_) {
        // Base64 inválido: cai para as próximas opções.
      }
    }
    final url = item.imageUrl;
    if (url != null && url.isNotEmpty) {
      return Image.network(
        url,
        height: height,
        width: width,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) =>
            _photoPlaceholder(height, width),
      );
    }
    final path = item.imagePath;
    if (path != null && path.isNotEmpty) {
      return Image.file(
        File(path),
        height: height,
        width: width,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) =>
            _photoPlaceholder(height, width),
      );
    }
    return _photoPlaceholder(height, width);
  }
}

Widget _photoPlaceholder(double? height, double? width) {
  return Container(
    height: height,
    width: width,
    color: Colors.grey.shade200,
    child: const Center(
      child: Icon(Icons.image_not_supported_outlined, color: Colors.grey),
    ),
  );
}

Widget typeChip(ItemModel item) {
  if (item.isReturned) {
    return const Chip(
      avatar: Icon(Icons.check_circle, size: 16, color: Colors.white),
      label: Text('Devolvido'),
      backgroundColor: Colors.grey,
      labelStyle: TextStyle(color: Colors.white, fontSize: 12),
      visualDensity: VisualDensity.compact,
    );
  }
  final isLost = item.isLost;
  return Chip(
    avatar: Icon(
      isLost ? Icons.search : Icons.volunteer_activism,
      size: 16,
      color: Colors.white,
    ),
    label: Text(isLost ? 'Perdido' : 'Encontrado'),
    backgroundColor: isLost ? Colors.deepOrange : Colors.green,
    labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
    visualDensity: VisualDensity.compact,
  );
}

// ---------------------------------------------------------------------------
// Boas-vindas
// ---------------------------------------------------------------------------

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset(
                  'assets/icons/dreamflow_icon.jpg',
                  height: 110,
                  width: 110,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Achados da Cidade',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              const Text(
                'Mapa colaborativo de itens perdidos e encontrados em Atalaia.\n'
                'Perdeu algo? Achou algo? Registre aqui e ajude a devolver.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 30),
              if (auth.isAuthenticated) ...[
                Text('Olá, ${auth.displayName}!'),
                const SizedBox(height: 12),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: () => context.go('/home'),
                  child: const Text('Ir para o mapa'),
                ),
              ] else ...[
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: () => context.go('/login'),
                  child: const Text('Entrar'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: () => context.go('/login?cadastro=1'),
                  child: const Text('Criar conta'),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () => context.go('/home'),
                  child: const Text('Continuar como visitante'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Login / Cadastro
// ---------------------------------------------------------------------------

class LoginScreen extends StatefulWidget {
  final bool startInRegisterMode;

  const LoginScreen({super.key, this.startInRegisterMode = false});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  late bool _registerMode;
  bool _loading = false;
  bool _showPassword = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _registerMode = widget.startInRegisterMode;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = context.read<AuthService>();
    try {
      if (_registerMode) {
        await auth.signUp(
          name: _nameController.text.trim(),
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      } else {
        await auth.signIn(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      }
      if (mounted) context.go('/home');
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Algo deu errado. Tente de novo.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_registerMode ? 'Criar conta' : 'Entrar'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/'),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _registerMode
                    ? 'Crie sua conta para publicar registros.'
                    : 'Entre para publicar e gerenciar seus registros.',
                style: const TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 20),
              if (_registerMode) ...[
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Seu nome',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                  validator: (value) =>
                      value == null || value.trim().isEmpty
                          ? 'Informe seu nome'
                          : null,
                ),
                const SizedBox(height: 14),
              ],
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'E-mail',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.email_outlined),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Informe seu e-mail';
                  }
                  if (!value.contains('@')) return 'E-mail inválido';
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _passwordController,
                obscureText: !_showPassword,
                decoration: InputDecoration(
                  labelText: 'Senha',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _showPassword
                          ? Icons.visibility_off
                          : Icons.visibility,
                    ),
                    onPressed: () =>
                        setState(() => _showPassword = !_showPassword),
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Informe sua senha';
                  }
                  if (_registerMode && value.length < 6) {
                    return 'A senha precisa ter pelo menos 6 caracteres';
                  }
                  return null;
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.red),
                ),
              ],
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed: _loading ? null : _submit,
                child: _loading
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_registerMode ? 'Criar conta' : 'Entrar'),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: _loading
                    ? null
                    : () => setState(() {
                          _registerMode = !_registerMode;
                          _error = null;
                        }),
                child: Text(
                  _registerMode
                      ? 'Já tenho conta — entrar'
                      : 'Não tenho conta — criar agora',
                ),
              ),
              TextButton(
                onPressed: () => context.go('/home'),
                child: const Text('Continuar como visitante'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tela principal: mapa + lista
// ---------------------------------------------------------------------------

enum _Filter { todos, perdidos, encontrados, devolvidos }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0; // 0 = mapa, 1 = lista
  String _searchQuery = '';
  _Filter _filter = _Filter.todos;

  LatLng _center = kAtalaia;
  bool _locationReady = false;

  @override
  void initState() {
    super.initState();
    _resolveLocation();
  }

  Future<void> _resolveLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) setState(() => _locationReady = true);
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) setState(() => _locationReady = true);
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        timeLimit: const Duration(seconds: 8),
      );
      if (mounted) {
        setState(() {
          _center = LatLng(position.latitude, position.longitude);
          _locationReady = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _locationReady = true);
    }
  }

  List<ItemModel> _applyFilters(List<ItemModel> items) {
    final query = normalizeText(_searchQuery);
    return items.where((item) {
      switch (_filter) {
        case _Filter.todos:
          break;
        case _Filter.perdidos:
          if (!item.isLost || item.isReturned) return false;
          break;
        case _Filter.encontrados:
          if (!item.isFound || item.isReturned) return false;
          break;
        case _Filter.devolvidos:
          if (!item.isReturned) return false;
          break;
      }
      if (query.isEmpty) return true;
      final haystack = normalizeText(
        '${item.title} ${item.description} ${item.category} '
        '${item.neighborhood ?? ''}',
      );
      return haystack.contains(query);
    }).toList();
  }

  void _openAdd() {
    final auth = context.read<AuthService>();
    if (auth.isAuthenticated) {
      context.push('/add');
    } else {
      showMessage(context, 'Faça login para publicar um registro.');
      context.push('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();
    final filtered = _applyFilters(itemService.items);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Achados da Cidade'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Voltar',
          onPressed: () => context.go('/'),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.person_outline),
            tooltip: auth.isAuthenticated ? 'Meus registros' : 'Entrar',
            onPressed: () =>
                context.push(auth.isAuthenticated ? '/meus' : '/login'),
          ),
          if (auth.isAuthenticated)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Sair',
              onPressed: () async {
                await auth.signOut();
                if (context.mounted) {
                  showMessage(context, 'Você saiu da conta.');
                }
              },
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              onChanged: (value) => setState(() => _searchQuery = value),
              decoration: InputDecoration(
                hintText: 'Pesquisar por título, categoria ou bairro...',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                _filterChip('Todos', _Filter.todos),
                _filterChip('Perdidos', _Filter.perdidos),
                _filterChip('Encontrados', _Filter.encontrados),
                _filterChip('Devolvidos', _Filter.devolvidos),
              ],
            ),
          ),
          Expanded(
            child: itemService.isLoading
                ? const Center(child: CircularProgressIndicator())
                : itemService.errorMessage != null
                    ? _errorView(itemService.errorMessage!)
                    : IndexedStack(
                        index: _tab,
                        children: [
                          _buildMap(filtered),
                          _buildList(filtered),
                        ],
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAdd,
        icon: const Icon(Icons.add),
        label: const Text('Novo registro'),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: 'Mapa',
          ),
          NavigationDestination(
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt),
            label: 'Lista',
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, _Filter filter) {
    final selected = _filter == filter;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _filter = filter),
      ),
    );
  }

  Widget _errorView(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.cloud_off, size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _buildMap(List<ItemModel> items) {
    if (!_locationReady) {
      return const Center(child: CircularProgressIndicator());
    }
    final markers = items.map((item) {
      final color = item.isReturned
          ? Colors.grey
          : (item.isLost ? Colors.deepOrange : Colors.green);
      return Marker(
        point: LatLng(item.latitude, item.longitude),
        width: 44,
        height: 44,
        child: GestureDetector(
          onTap: () => context.push('/item/${item.id}'),
          child: Icon(
            item.isReturned ? Icons.check_circle : Icons.location_on,
            color: color,
            size: 40,
          ),
        ),
      );
    }).toList();

    return FlutterMap(
      options: MapOptions(
        initialCenter: _center,
        initialZoom: 14,
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.achados_dacidade',
          maxZoom: 19,
        ),
        MarkerLayer(markers: markers),
      ],
    );
  }

  Widget _buildList(List<ItemModel> items) {
    if (items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Nenhum registro encontrado.\n'
            'Toque em "Novo registro" para publicar o primeiro.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return Card(
          child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: itemPhoto(item, height: 56, width: 56),
            ),
            title: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${item.category}'
              '${item.neighborhood != null && item.neighborhood!.isNotEmpty ? ' • ${item.neighborhood}' : ''}'
              ' • ${relativeDate(item.createdAt)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: typeChip(item),
            onTap: () => context.push('/item/${item.id}'),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Cadastro de novo registro
// ---------------------------------------------------------------------------

class AddItemScreen extends StatefulWidget {
  const AddItemScreen({super.key});

  @override
  State<AddItemScreen> createState() => _AddItemScreenState();
}

class _AddItemScreenState extends State<AddItemScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _neighborhoodController = TextEditingController();
  final _proofController = TextEditingController();
  final _phoneController = TextEditingController();

  String _type = ItemModel.typeEncontrado;
  String _category = ItemModel.categories.last;

  LatLng _selectedLocation = kAtalaia;
  bool _gettingLocation = true;

  File? _selectedImage;
  final ImagePicker _picker = ImagePicker();

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _setCurrentLocation();
    _loadSavedPhone();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _neighborhoodController.dispose();
    _proofController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedPhone() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('whatsapp');
    if (saved != null && saved.isNotEmpty && mounted) {
      _phoneController.text = saved;
    }
  }

  Future<void> _setCurrentLocation() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        timeLimit: const Duration(seconds: 8),
      );
      if (mounted) {
        setState(() {
          _selectedLocation = LatLng(position.latitude, position.longitude);
          _gettingLocation = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _gettingLocation = false);
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    // Comprime já na captura: a foto vai em base64 para o Firestore,
    // que aceita no máximo 1 MB por documento.
    final image = await _picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (image != null && mounted) {
      setState(() => _selectedImage = File(image.path));
    }
  }

  Future<void> _saveItem() async {
    final auth = context.read<AuthService>();
    if (!auth.isAuthenticated) {
      showMessage(context, 'Faça login para publicar um registro.');
      context.push('/login');
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    setState(() => _saving = true);
    final itemService = context.read<ItemService>();
    final id = const Uuid().v4();

    try {
      String? imageBase64;
      if (_selectedImage != null) {
        imageBase64 = await itemService.encodePhoto(_selectedImage!);
      }

      final phone = onlyDigits(_phoneController.text);
      final item = ItemModel(
        id: id,
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        latitude: _selectedLocation.latitude,
        longitude: _selectedLocation.longitude,
        category: _category,
        type: _type,
        status: ItemModel.statusAberto,
        imageBase64: imageBase64,
        createdAt: DateTime.now(),
        authorId: auth.uid ?? '',
        authorName: auth.displayName,
        contactPhone: phone,
        proofHint: _proofController.text.trim().isEmpty
            ? null
            : _proofController.text.trim(),
        neighborhood: _neighborhoodController.text.trim().isEmpty
            ? null
            : _neighborhoodController.text.trim(),
      );

      await itemService.addItem(item);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('whatsapp', phone);

      if (mounted) {
        showMessage(context, 'Registro publicado no mapa!');
        context.go('/home');
      }
    } on ItemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'Não foi possível salvar. Verifique sua conexão e tente de novo.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Novo registro'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'O que aconteceu?',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _typeCard(
                    label: 'Achei algo',
                    icon: Icons.volunteer_activism,
                    selected: _type == ItemModel.typeEncontrado,
                    onTap: () =>
                        setState(() => _type = ItemModel.typeEncontrado),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _typeCard(
                    label: 'Perdi algo',
                    icon: Icons.search,
                    selected: _type == ItemModel.typePerdido,
                    onTap: () =>
                        setState(() => _type = ItemModel.typePerdido),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Título (ex.: Carteira preta, Chave com chaveiro azul)',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Informe um título'
                  : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Descrição',
                hintText: 'Conte onde e como foi, sem revelar detalhes '
                    'que só o dono sabe.',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              value: _category,
              decoration: const InputDecoration(
                labelText: 'Categoria',
                border: OutlineInputBorder(),
              ),
              items: ItemModel.categories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _category = value);
              },
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _neighborhoodController,
              decoration: const InputDecoration(
                labelText: 'Bairro ou ponto de referência (opcional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Foto do item',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),
            Center(
              child: _selectedImage != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        _selectedImage!,
                        height: 140,
                        width: 140,
                        fit: BoxFit.cover,
                      ),
                    )
                  : Container(
                      height: 140,
                      width: 140,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.grey.shade400),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.photo_camera_outlined,
                              size: 32, color: Colors.grey),
                          SizedBox(height: 4),
                          Text('Sem foto',
                              style:
                                  TextStyle(color: Colors.grey, fontSize: 12)),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt, size: 18),
                  label: const Text('Câmera'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Galeria'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const Text(
              'Local no mapa',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 4),
            const Text(
              'Toque no mapa para marcar o local exato.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Container(
              height: 220,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey),
                borderRadius: BorderRadius.circular(10),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: _gettingLocation
                    ? const Center(child: CircularProgressIndicator())
                    : FlutterMap(
                        options: MapOptions(
                          initialCenter: _selectedLocation,
                          initialZoom: 15,
                          onTap: (tapPosition, point) {
                            setState(() => _selectedLocation = point);
                          },
                        ),
                        children: [
                          TileLayer(
                            urlTemplate:
                                'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.achados_dacidade',
                            maxZoom: 19,
                          ),
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: _selectedLocation,
                                width: 50,
                                height: 50,
                                child: const Icon(
                                  Icons.location_on,
                                  color: Colors.red,
                                  size: 45,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  setState(() => _gettingLocation = true);
                  _setCurrentLocation();
                },
                icon: const Icon(Icons.my_location, size: 16),
                label: const Text('Usar minha localização'),
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _proofController,
              decoration: const InputDecoration(
                labelText: 'Detalhe secreto (opcional)',
                hintText: 'Algo que só o dono sabe. Não aparece '
                    'publicamente: serve para confirmar a posse.',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Seu WhatsApp (com DDD)',
                hintText: 'Ex.: 82 99999-9999',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final digits = onlyDigits(value ?? '');
                if (digits.length < 10) {
                  return 'Informe um WhatsApp válido com DDD';
                }
                return null;
              },
            ),
            const SizedBox(height: 6),
            const Text(
              'Seu número só aparece para quem comprovar ser o dono '
              '(ou para você, se alguém achar seu item).',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              onPressed: _saving ? null : _saveItem,
              child: _saving
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Publicar no mapa'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _typeCard({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primaryContainer
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? colorScheme.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: selected ? colorScheme.primary : null),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Detalhes do item + fluxo de prova de posse
// ---------------------------------------------------------------------------

class ItemDetailScreen extends StatefulWidget {
  final String itemId;

  const ItemDetailScreen({super.key, required this.itemId});

  @override
  State<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends State<ItemDetailScreen> {
  bool _contactRevealed = false;
  bool _working = false;

  Future<void> _startClaim(ItemModel item) async {
    final hint = item.proofHint;
    if (hint == null || hint.trim().isEmpty) {
      setState(() => _contactRevealed = true);
      return;
    }

    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirme que é seu'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Descreva um detalhe do item que só o dono saberia '
              '(ex.: o que tinha dentro, uma marca, uma cor específica).',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'Detalhe do item',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    if (proofMatches(controller.text, hint)) {
      setState(() => _contactRevealed = true);
      showMessage(context, 'Detalhe confirmado! Contato liberado.');
    } else {
      showMessage(
        context,
        'O detalhe não confere. Tente lembrar de algo específico do item.',
      );
    }
  }

  Future<void> _changeStatus(ItemModel item, String status) async {
    setState(() => _working = true);
    try {
      await context.read<ItemService>().updateStatus(item.id, status);
      if (mounted) {
        showMessage(
          context,
          status == ItemModel.statusDevolvido
              ? 'Item marcado como devolvido. Obrigado!'
              : 'Registro reaberto.',
        );
      }
    } on ItemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteItem(ItemModel item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir registro?'),
        content: const Text(
          'O registro e a foto serão removidos do mapa para sempre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _working = true);
    try {
      await context.read<ItemService>().deleteItem(item);
      if (mounted) {
        showMessage(context, 'Registro excluído.');
        context.go('/home');
      }
    } on ItemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();
    final item = itemService.itemById(widget.itemId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Detalhes'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: item == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Registro não encontrado. Ele pode ter sido excluído.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : _buildBody(context, item, auth),
    );
  }

  Widget _buildBody(BuildContext context, ItemModel item, AuthService auth) {
    final isAuthor = auth.isAuthenticated && auth.uid == item.authorId;
    final point = LatLng(item.latitude, item.longitude);

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        itemPhoto(item, height: 240, width: double.infinity),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  typeChip(item),
                  const SizedBox(width: 8),
                  Chip(
                    label: Text(item.category),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                item.title,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${relativeDate(item.createdAt)}'
                '${item.neighborhood != null && item.neighborhood!.isNotEmpty ? ' • ${item.neighborhood}' : ''}'
                ' • por ${item.authorName}',
                style: const TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 12),
              if (item.description.isNotEmpty) ...[
                Text(item.description),
                const SizedBox(height: 16),
              ],
              Container(
                height: 180,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: point,
                      initialZoom: 15,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.achados_dacidade',
                        maxZoom: 19,
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: point,
                            width: 44,
                            height: 44,
                            child: Icon(
                              item.isReturned
                                  ? Icons.check_circle
                                  : Icons.location_on,
                              color: item.isReturned
                                  ? Colors.grey
                                  : (item.isLost
                                      ? Colors.deepOrange
                                      : Colors.green),
                              size: 40,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (item.isReturned)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.green.shade200),
                  ),
                  child: const Text(
                    'Este item já foi devolvido ao dono. 🎉',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF14532D),
                    ),
                  ),
                ),
              if (isAuthor) ...[
                const SizedBox(height: 8),
                if (item.isOpen)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _working
                        ? null
                        : () => _changeStatus(
                            item, ItemModel.statusDevolvido),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Marcar como devolvido'),
                  )
                else
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: _working
                        ? null
                        : () =>
                            _changeStatus(item, ItemModel.statusAberto),
                    icon: const Icon(Icons.replay),
                    label: const Text('Reabrir registro'),
                  ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    foregroundColor: Colors.red,
                  ),
                  onPressed: _working ? null : () => _deleteItem(item),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Excluir registro'),
                ),
              ] else if (item.isOpen) ...[
                if (!_contactRevealed)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                    onPressed: () => _startClaim(item),
                    icon: Icon(
                        item.isFound ? Icons.pan_tool : Icons.volunteer_activism),
                    label: Text(item.isFound ? 'É meu!' : 'Eu achei!'),
                  )
                else
                  _contactCard(item),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openWhatsApp(ItemModel item) async {
    final digits = onlyDigits(item.contactPhone);
    final waNumber =
        (digits.length == 10 || digits.length == 11) ? '55$digits' : digits;
    final message = "Olá! Vi seu registro no Achados da Cidade "
        "sobre o item '${item.title}'.";
    final uri = Uri.parse(
      'https://wa.me/$waNumber?text=${Uri.encodeComponent(message)}',
    );
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      showMessage(
        context,
        'Não foi possível abrir o WhatsApp. '
        'Número: ${formatPhoneBr(item.contactPhone)}',
      );
    }
  }

  Widget _contactCard(ItemModel item) {
    final phone = item.contactPhone;
    final formattedPhone = formatPhoneBr(phone);
    final hasWhatsAppNumber = onlyDigits(phone).length >= 10;
    // Cores escuras explícitas: o fundo do cartão é verde-claro nos dois
    // temas, então os textos precisam ser escuros para ficarem legíveis
    // também no tema escuro.
    const titleColor = Color(0xFF14532D);
    const bodyColor = Color(0xFF374151);
    const phoneColor = Color(0xFF111827);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Contato liberado',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.isFound
                ? 'Fale com ${item.authorName}, que encontrou o item:'
                : 'Fale com ${item.authorName}, que perdeu o item:',
            style: const TextStyle(color: bodyColor),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  phone.isEmpty ? 'Contato não informado' : formattedPhone,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: phoneColor,
                  ),
                ),
              ),
              if (phone.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.copy, color: titleColor),
                  tooltip: 'Copiar número',
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: formattedPhone),
                    );
                    if (mounted) {
                      showMessage(context, 'Número copiado!');
                    }
                  },
                ),
            ],
          ),
          if (hasWhatsAppNumber) ...[
            const SizedBox(height: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: const Color(0xFF128C7E),
                foregroundColor: Colors.white,
              ),
              onPressed: () => _openWhatsApp(item),
              icon: const Icon(Icons.chat),
              label: const Text('Chamar no WhatsApp'),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
            'Combine a entrega em um local público e movimentado '
            '(praça, comércio ou escola), de preferência durante o dia.',
            style: TextStyle(color: Colors.grey),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Meus registros
// ---------------------------------------------------------------------------

class MyItemsScreen extends StatelessWidget {
  const MyItemsScreen({super.key});

  Future<void> _confirmDelete(BuildContext context, ItemModel item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir registro?'),
        content: const Text(
          'O registro e a foto serão removidos do mapa para sempre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await context.read<ItemService>().deleteItem(item);
      if (context.mounted) showMessage(context, 'Registro excluído.');
    } on ItemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final itemService = context.watch<ItemService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meus registros'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: !auth.isAuthenticated
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Entre na sua conta para ver seus registros.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () => context.go('/login'),
                      child: const Text('Entrar'),
                    ),
                  ],
                ),
              ),
            )
          : Builder(
              builder: (context) {
                final mine = itemService.itemsByAuthor(auth.uid ?? '');
                if (mine.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'Você ainda não publicou nenhum registro.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: () => context.push('/add'),
                            icon: const Icon(Icons.add),
                            label: const Text('Novo registro'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: mine.length,
                  itemBuilder: (context, index) {
                    final item = mine[index];
                    return Card(
                      child: ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: itemPhoto(item, height: 56, width: 56),
                        ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${item.category} • ${relativeDate(item.createdAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) async {
                            if (action == 'devolvido') {
                              await itemService.updateStatus(
                                  item.id, ItemModel.statusDevolvido);
                            } else if (action == 'reabrir') {
                              await itemService.updateStatus(
                                  item.id, ItemModel.statusAberto);
                            } else if (action == 'excluir') {
                              await _confirmDelete(context, item);
                            }
                          },
                          itemBuilder: (context) => [
                            if (item.isOpen)
                              const PopupMenuItem(
                                value: 'devolvido',
                                child: Text('Marcar como devolvido'),
                              )
                            else
                              const PopupMenuItem(
                                value: 'reabrir',
                                child: Text('Reabrir registro'),
                              ),
                            const PopupMenuItem(
                              value: 'excluir',
                              child: Text('Excluir'),
                            ),
                          ],
                        ),
                        onTap: () => context.push('/item/${item.id}'),
                      ),
                    );
                  },
                );
              },
            ),
      floatingActionButton: auth.isAuthenticated
          ? FloatingActionButton.extended(
              onPressed: () => context.push('/add'),
              icon: const Icon(Icons.add),
              label: const Text('Novo registro'),
            )
          : null,
    );
  }
}
