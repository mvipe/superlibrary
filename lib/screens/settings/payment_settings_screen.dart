import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../config/supabase_config.dart';
import '../../services/razorpay_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// Payment Settings — the owner connects THEIR OWN Razorpay account, so every
/// fee collected through Razorpay lands directly in the owner's bank account
/// (not SuperLibrary's).
///
/// The Key ID is stored on the library. The Key SECRET (optional — needed
/// only so students can buy their seat online) is sent once to a locked
/// server table no app user can read back; the server uses it to create and
/// verify each payment.
class PaymentSettingsScreen extends StatefulWidget {
  const PaymentSettingsScreen({super.key});

  @override
  State<PaymentSettingsScreen> createState() => _PaymentSettingsScreenState();
}

class _PaymentSettingsScreenState extends State<PaymentSettingsScreen> {
  late final _key = TextEditingController(
      text: SupabaseService.instance.library?.razorpayKeyId ?? '');
  final _secret = TextEditingController();
  bool _saving = false;
  bool _testing = false;
  bool _savingSecret = false;
  bool _hideSecret = true;
  /// null = still checking
  bool? _online;

  @override
  void initState() {
    super.initState();
    _loadOnline();
  }

  Future<void> _loadOnline() async {
    final id = SupabaseService.instance.libraryId;
    if (id == null || !SupabaseConfig.isConfigured) {
      setState(() => _online = false);
      return;
    }
    try {
      final r = await Supabase.instance.client
          .rpc('library_online_payments', params: {'p_library_id': id});
      if (mounted) setState(() => _online = r == true);
    } catch (_) {
      if (mounted) setState(() => _online = false);
    }
  }

  Future<void> _saveSecret() async {
    final id = SupabaseService.instance.libraryId;
    final sec = _secret.text.trim();
    if (id == null) return;
    if (sec.length < 10) {
      _toast('Paste the full Key Secret from Razorpay → API Keys');
      return;
    }
    if (!_connected) {
      _toast('Save your Key ID first');
      return;
    }
    setState(() => _savingSecret = true);
    try {
      final r = await Supabase.instance.client.rpc('set_razorpay_secret',
          params: {'p_library_id': id, 'p_secret': sec});
      final ok = r is Map && r['ok'] == true;
      if (!mounted) return;
      _toast(ok
          ? 'Saved. Students can now buy their seat online.'
          : (r is Map ? '${r['message']}' : 'Could not save'));
      if (ok) _secret.clear();
      await _loadOnline();
    } catch (e) {
      if (mounted) _toast('Could not save. Run supabase_v7_fixes.sql first. ($e)');
    } finally {
      if (mounted) setState(() => _savingSecret = false);
    }
  }

  bool get _connected =>
      SupabaseService.instance.library?.hasRazorpay ?? false;

  @override
  void dispose() {
    _key.dispose();
    _secret.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _save() async {
    final k = _key.text.trim();
    if (!RegExp(r'^rzp_(live|test)_[A-Za-z0-9]{8,}$').hasMatch(k)) {
      _toast('Enter a valid Key ID — it starts with rzp_live_ or rzp_test_');
      return;
    }
    setState(() => _saving = true);
    try {
      await SupabaseService.instance.setRazorpayKey(k);
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('Razorpay connected');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('Could not save. Run supabase_v6_testing_fixes.sql first. ($e)');
    }
  }

  Future<void> _disconnect() async {
    final ok = await confirmDialog(context,
        title: 'Disconnect Razorpay?',
        message: 'Online fee collection will stop until you connect again. '
            'Cash payments keep working.',
        confirmLabel: 'Disconnect');
    if (ok != true) return;
    await SupabaseService.instance.setRazorpayKey('');
    if (!mounted) return;
    _key.clear();
    setState(() {});
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    final lib = SupabaseService.instance.library;
    final r = await RazorpayService.instance.checkout(
      amount: 1,
      memberName: lib?.adminName ?? 'Owner',
      description: 'Test payment',
      contact: lib?.adminPhone ?? '',
      email: lib?.adminEmail ?? '',
      keyId: lib?.razorpayKeyId,
      businessName: lib?.name,
    );
    if (!mounted) return;
    setState(() => _testing = false);
    _toast(r.success
        ? 'Test payment successful (${r.paymentId}). Razorpay is working.'
        : (r.message ?? 'Payment cancelled'));
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connected;
    final isTest = (_key.text).startsWith('rzp_test_');
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('Payment Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
        children: [
          PremiumCard(
            child: Row(
              children: [
                TintedIcon(
                  icon: connected
                      ? Icons.verified_rounded
                      : Icons.link_off_rounded,
                  color: connected ? AppColors.success : AppColors.warning,
                  bg: connected ? AppColors.successBg : AppColors.warningBg,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          connected
                              ? 'Razorpay connected'
                              : 'Razorpay not connected',
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700, fontSize: 15.5)),
                      const SizedBox(height: 2),
                      Text(
                          connected
                              ? (isTest
                                  ? 'TEST mode — no real money moves'
                                  : 'LIVE — fees go to your Razorpay account')
                              : 'Connect to collect fees by UPI / card online',
                          style: GoogleFonts.lexend(
                              fontSize: 12.5, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text('Razorpay Key ID',
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                  color: AppColors.ink)),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'rzp_live_XXXXXXXXXXXXXX',
              prefixIcon: Icon(Icons.key_rounded, size: 20),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: Colors.white))
                  : Text(connected ? 'Update Key' : 'Connect Razorpay'),
            ),
          ),
          if (connected) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _testing ? null : _test,
                    icon: const Icon(Icons.bolt_rounded, size: 18),
                    label: const Text('Test ₹1'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _disconnect,
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger),
                    icon: const Icon(Icons.link_off_rounded, size: 18),
                    label: const Text('Disconnect'),
                  ),
                ),
              ],
            ),
          ],
          if (connected) ...[
            const SizedBox(height: 26),
            Row(
              children: [
                Expanded(
                  child: Text('Students buy seats online',
                      style: GoogleFonts.lexend(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                if (_online != null)
                  StatusChip(
                    label: _online! ? 'ON' : 'OFF',
                    color: _online! ? AppColors.success : AppColors.inkSoft,
                    bg: _online! ? AppColors.successBg : AppColors.divider,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
                'Add your Razorpay Key SECRET once. It is kept on the server '
                'in a locked table — nobody can read it back, not even from '
                'this screen. It lets students pick a seat & plan in their '
                'app and pay you directly.',
                style: GoogleFonts.lexend(
                    fontSize: 12.5, height: 1.4, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            TextField(
              controller: _secret,
              autocorrect: false,
              enableSuggestions: false,
              obscureText: _hideSecret,
              decoration: InputDecoration(
                hintText: _online == true
                    ? 'Saved — paste a new one to replace'
                    : 'Razorpay Key Secret',
                prefixIcon: const Icon(Icons.lock_rounded, size: 20),
                suffixIcon: IconButton(
                  icon: Icon(_hideSecret
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded),
                  onPressed: () => setState(() => _hideSecret = !_hideSecret),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _savingSecret ? null : _saveSecret,
                icon: const Icon(Icons.shield_rounded, size: 18),
                label: Text(_savingSecret
                    ? 'Saving…'
                    : (_online == true ? 'Replace Key Secret' : 'Save Key Secret')),
              ),
            ),
          ],
          const SizedBox(height: 24),
          PremiumCard(
            color: AppColors.cardAlt,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Where do I find my Key ID?',
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 8),
                for (final s in const [
                  '1. Log in to dashboard.razorpay.com (complete KYC for LIVE).',
                  '2. Go to Account & Settings → API Keys.',
                  '3. Generate Key, copy the Key ID (rzp_live_…) and paste it here.',
                  '4. For student online seat booking, also paste the Key Secret in the box above (it is stored only on the server).',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(s,
                        style: GoogleFonts.lexend(
                            fontSize: 12.5,
                            height: 1.4,
                            color: AppColors.inkSoft)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
