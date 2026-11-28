import 'package:material_ui/material_ui.dart';

import '../layanan/sesi.dart';

class LayarLogin extends StatefulWidget {
  final void Function(String email, String sandi) onMasuk;
  const LayarLogin({super.key, required this.onMasuk});

  @override
  State<LayarLogin> createState() => _LayarLoginState();
}

class _LayarLoginState extends State<LayarLogin> {
  final _email = TextEditingController();
  final _sandi = TextEditingController();
  bool _proses = false;
  String? _galat;

  Future<void> _masuk() async {
    setState(() { _proses = true; _galat = null; });
    try {
      await sb.auth.signInWithPassword(email: _email.text.trim(), password: _sandi.text);
      widget.onMasuk(_email.text.trim(), _sandi.text);
    } catch (e) {
      setState(() => _galat = 'Gagal masuk. Periksa email/kata sandi dan internet.');
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const SizedBox(height: 40),
              Icon(Icons.forest, size: 64, color: Colors.green.shade800),
              const SizedBox(height: 8),
              Text('Absen Reklamasi', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
              const Text('PT Hamparan Mulya', textAlign: TextAlign.center),
              const SizedBox(height: 32),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email akun', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _sandi,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Kata sandi', border: OutlineInputBorder()),
                onSubmitted: (_) => _masuk(),
              ),
              const SizedBox(height: 16),
              if (_galat != null) Text(_galat!, style: const TextStyle(color: Colors.red)),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _proses ? null : _masuk,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: _proses ? const CircularProgressIndicator() : const Text('Masuk'),
              ),
              const SizedBox(height: 16),
              const Text('Penyetelan HP kiosk: login SEKALI dengan akun GL/admin (atau akun kiosk). '
                  'Setelah itu aplikasi selalu langsung terbuka ke layar absen dan login ulang sendiri.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
            ],
          ),
        ),
      );
}
