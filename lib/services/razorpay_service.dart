import 'dart:async';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../config/razorpay_config.dart';

class PaymentResult {
  final bool success;
  final String? paymentId;
  final String? orderId;
  final String? signature;
  final String? message;
  PaymentResult(this.success,
      {this.paymentId, this.orderId, this.signature, this.message});
}

/// Wraps Razorpay's callback API in a single awaitable [checkout] call.
///
/// NOTE: For production you must create the order and verify the returned
/// signature on a server (Supabase Edge Function) with your key SECRET. The
/// client only ever holds the public key ID.
class RazorpayService {
  RazorpayService._();
  static final instance = RazorpayService._();

  Razorpay? _rzp;
  Completer<PaymentResult>? _completer;

  /// Opens Razorpay checkout and waits for the result.
  ///
  /// [keyId] — the account the money goes to. Fee collection passes the
  /// library owner's own key (Payment Settings); when null the platform key
  /// from [RazorpayConfig] is used (SuperLibrary subscription).
  Future<PaymentResult> checkout({
    required double amount,
    required String memberName,
    required String description,
    String contact = '',
    String email = '',
    String? keyId,
    String? businessName,
    /// Razorpay order created on the server. When given, Razorpay returns a
    /// signature the server can verify, so the payment cannot be faked.
    String? orderId,
  }) {
    final key = (keyId ?? '').trim().isNotEmpty ? keyId!.trim() : RazorpayConfig.keyId;
    if (!RazorpayConfig.isValidKey(key)) {
      return Future.value(PaymentResult(false,
          message: 'Razorpay is not connected. Add your Key ID in '
              'Master → Payment Settings.'));
    }
    if (amount < 1) {
      return Future.value(
          PaymentResult(false, message: 'Amount must be at least ₹1'));
    }
    // A previous checkout that never reported back must not block this one.
    _finish(PaymentResult(false, message: 'Cancelled'));

    _completer = Completer<PaymentResult>();
    _rzp = Razorpay();
    _rzp!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onSuccess);
    _rzp!.on(Razorpay.EVENT_PAYMENT_ERROR, _onError);
    _rzp!.on(Razorpay.EVENT_EXTERNAL_WALLET, _onWallet);

    final options = {
      'key': key,
      'amount': (amount * 100).round(), // paise
      'currency': RazorpayConfig.currency,
      'name': (businessName ?? '').isNotEmpty
          ? businessName
          : RazorpayConfig.companyName,
      'description': description,
      if ((orderId ?? '').isNotEmpty) 'order_id': orderId,
      'prefill': {
        'contact': contact.replaceAll(RegExp(r'[^0-9+]'), ''),
        'email': email,
        'name': memberName,
      },
      'retry': {'enabled': true, 'max_count': 2},
      'theme': {'color': '#DC2626'},
    };

    try {
      _rzp!.open(options);
    } catch (e) {
      _finish(PaymentResult(false, message: e.toString()));
    }
    return _completer!.future;
  }

  void _onSuccess(PaymentSuccessResponse r) => _finish(PaymentResult(true,
      paymentId: r.paymentId, orderId: r.orderId, signature: r.signature));

  void _onError(PaymentFailureResponse r) =>
      _finish(PaymentResult(false, message: r.message ?? 'Payment failed'));

  void _onWallet(ExternalWalletResponse r) =>
      _finish(PaymentResult(false, message: 'Wallet: ${r.walletName}'));

  void _finish(PaymentResult result) {
    _rzp?.clear();
    _rzp = null;
    if (_completer != null && !_completer!.isCompleted) {
      _completer!.complete(result);
    }
  }
}
