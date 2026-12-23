/// Razorpay checkout configuration.
///
/// Get your keys from: Razorpay Dashboard -> Settings -> API Keys.
/// Use the TEST key (rzp_test_...) while developing; switch to the LIVE key
/// (rzp_live_...) only for production.
///
/// SECURITY: For real money you must verify the payment signature on a server
/// (a Supabase Edge Function) and never ship the key SECRET in the app — only
/// the key ID below is safe on the client.
class RazorpayConfig {
  /// SuperLibrary's own key — used ONLY for the app subscription purchase.
  /// Library fees use each owner's own key (Master → Payment Settings).
  static const String keyId = 'rzp_live_R7tlFzlaUZksBD';

  /// BUG FIX: this used to be `!keyId.contains(keyId)`, which is always
  /// false, so Razorpay never opened anywhere in the app.
  static bool get isConfigured => isValidKey(keyId);

  static bool isValidKey(String? k) =>
      k != null && RegExp(r'^rzp_(live|test)_[A-Za-z0-9]{8,}$').hasMatch(k.trim());

  static const String companyName = 'SuperLibrary';
  static const String currency = 'INR';
}
