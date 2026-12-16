# BeSmart-AI

An offline AI tutor for Android — a private, on-device study companion that works with no internet connection required.

## What It Does

BeSmart-AI runs a quantized language model directly on a student's phone, giving instant AI tutoring support with no dependency on mobile data or Wi-Fi. It's built for students in low-connectivity or high-cost-data environments who still deserve access to AI-powered learning help.

## How It Works

- **Local AI Models:** two tiers, both quantized to GGUF: BeSmart Lite (Qwen2.5 1.5B, ~924 MB) and BeSmart Standard (Gemma 2 2B, ~1.71 GB), chosen to balance capability with mobile hardware constraints.
- **Inference Engine:** The `llamafu` package runs the model entirely on-device — no network calls, no data leaving the phone.
- **Platform:** Flutter / Dart for the app, with native Android integration.

## Built With

Flutter · Dart · Android · Gemma 2 · Qwen2.5 · GGUF · llamafu · On-device inference · GitHub Actions

## Getting Started

```bash
flutter pub get
flutter run
```

## License

TBD
