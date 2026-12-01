import 'package:flutter/material.dart';

/// Dialog "Putar dari link". Mengembalikan URL (sudah di-trim) atau null.
///
/// Firmware menolak URL kurang dari 10 karakter ({"t":"nack","why":"bad_url"}),
/// jadi validasi ringan dilakukan di sini dulu.
Future<String?> showPlayLinkDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const _PlayLinkDialog(),
  );
}

class _PlayLinkDialog extends StatefulWidget {
  const _PlayLinkDialog();

  @override
  State<_PlayLinkDialog> createState() => _PlayLinkDialogState();
}

class _PlayLinkDialogState extends State<_PlayLinkDialog> {
  String _draft = '';
  String? _error;

  void _submit() {
    final url = _draft.trim();
    final uri = Uri.tryParse(url);
    final valid = url.length >= 10 &&
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;

    if (!valid) {
      setState(() => _error = 'Masukkan link http(s) yang lengkap');
      return;
    }

    Navigator.pop(context, url);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Putar dari link'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (v) {
              _draft = v;
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'URL audio',
              helperText: 'Link langsung ke file mp3/aac',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Device mengunduh audio sendiri lewat WiFi, jadi link harus publik.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Putar'),
        ),
      ],
    );
  }
}
