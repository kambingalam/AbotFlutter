import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/abot_conversation_service.dart';
import '../theme/app_theme.dart';

/// Riwayat obrolan pengemudi dengan ABOT (dari STT + jawaban AI firmware).
class ConversationScreen extends StatefulWidget {
  const ConversationScreen({super.key});

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  final ScrollController _scroll = ScrollController();
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AbotConversationService>().markRead();
      _jumpToBottom();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _confirmClear(AbotConversationService chat) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus riwayat obrolan?'),
        content: const Text('Riwayat hanya tersimpan di HP ini.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok == true) await chat.clear();
  }

  static String _clock(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<AbotConversationService>();
    final entries = chat.entries;

    // Pesan baru masuk saat layar terbuka: tandai dibaca & gulir ke bawah.
    if (entries.length != _lastCount) {
      _lastCount = entries.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        chat.markRead();
        _jumpToBottom();
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Obrolan dengan ABOT'),
        actions: [
          if (entries.isNotEmpty)
            IconButton(
              tooltip: 'Hapus riwayat',
              onPressed: () => _confirmClear(chat),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: entries.isEmpty
          ? const _EmptyState()
          : ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(AppSpacing.lg),
              itemCount: entries.length + (chat.waitingReply ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= entries.length) return const _ThinkingBubble();
                return _ChatBubble(
                  entry: entries[index],
                  clock: _clock(entries[index].time),
                );
              },
            ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.entry, required this.clock});

  final ChatEntry entry;
  final String clock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (entry.kind == ChatEntryKind.note) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Text(
            '$clock · ${entry.text}',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: Colors.grey.shade600,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      );
    }

    final fromDriver = entry.kind == ChatEntryKind.driver;
    final bubbleColor = fromDriver
        ? AppColors.primary
        : theme.colorScheme.surfaceContainerHighest;
    final textColor = fromDriver ? Colors.white : theme.colorScheme.onSurface;

    return Align(
      alignment: fromDriver ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(14),
              topRight: const Radius.circular(14),
              bottomLeft: Radius.circular(fromDriver ? 14 : 4),
              bottomRight: Radius.circular(fromDriver ? 4 : 14),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!fromDriver)
                Text(
                  'ABOT',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
              Text(entry.text, style: TextStyle(color: textColor)),
              if (entry.show != null) ...[
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.monitor, size: 13, color: Colors.grey.shade600),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Layar: ${entry.show}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 2),
              Align(
                alignment: Alignment.bottomRight,
                child: Text(
                  clock,
                  style: TextStyle(
                    fontSize: 10,
                    color: fromDriver ? Colors.white70 : Colors.grey.shade600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThinkingBubble extends StatelessWidget {
  const _ThinkingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('ABOT sedang berpikir...'),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 56, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            const Text(
              'Belum ada obrolan',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'Tahan tombol TALK di ABOT lalu bicara. Ucapanmu dan jawaban '
              'ABOT akan muncul di sini.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }
}
