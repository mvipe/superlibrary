# Razorpay — required: Flutter release builds are shrunk with R8.
-keepattributes *Annotation*
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keepattributes JavascriptInterface
-keep class com.razorpay.** { *; }
-keep class proguard.annotation.** { *; }
-dontwarn com.razorpay.**
-optimizations !method/inlining/*
-keepclasseswithmembers class * {
    public void onPayment*(...);
}

# SMS User Consent (OTP auto-read)
-keep class com.google.android.gms.auth.api.phone.** { *; }
