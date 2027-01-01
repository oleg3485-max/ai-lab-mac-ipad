# AI LAB — Gemma 4 26B-A4B distributed inference (Normal reference)

This source-only research snapshot documents the physically validated Normal configuration on an Apple M6 MacBook Pro (24 GiB unified memory) and iPad Pro M5. Direct wired TCP; iPhone and MacBook Air do not compute. This is not a public service or turnkey installer.

## Verified scope

- Local Gemma 4 26B-A4B Instruct MLX 4-bit; 30 transformer layers. Pro assigned 0–17, 14 resident and four streamed. iPad assigned 18–29, all 12 resident. Weights omitted.
- Authenticated TCP, epoch/request/sequence/position identity, HMAC, SHA-256 payload integrity, independently monitored memory pressure, thermal, swapout, memory warning and Metal admission. Strict zero after session close.
- Context limit 320 total, output ceiling 128, thinking disabled. Input length plus output cap minus one must fit.
- Cold GUI 680109 completed real code generation to EOT and passed ten bounded correctness tests. Warm 680110 was tested through the isolated local API, NOT warm GUI, with three successive EOT responses on one resident session, per-turn KV reset and final strict zero.
- benchmark.json separates native first token, first visible API text, API elapsed and median native decode gaps. MLX peak is not OS footprint; SSD counters are whole-system physical bytes, not per-file proof of weight reload.

## Source and reproducibility

The source directory includes original transport, session protocol, model math, resident segment, Mac runners, worker UI and a model-free protocol test; the scoped MLX Metal patch documents reference-equivalent quantized partition dispatch on MLX 0.32.5. It is not global GPU spoofing and applies only to the validated model and shapes. Validate independent references before adapting to other models or hardware.

Reproduction requires Xcode and a signed iPad worker, compatible MLX Swift/MLX 0.32.5, legal local Gemma weights/tokenizer, per-layer package preparation, a private coordinator/session adapter and an authenticated wired route. The private Bionic coordinator/registration, device identities, grant material, local paths, model packages, signed apps and raw prompt logs are deliberately omitted. This is a reference implementation and measured reproducibility guide, not a one-command deployment.

## Attribution and dependencies

- Google Gemma: https://ai.google.dev/gemma/docs/core/model_card_4 and https://huggingface.co/google/gemma-4-26B-A4B-it — upstream model terms.
- MLX: https://github.com/ml-explore/mlx (MIT; Apple Inc.; license included).
- MLX Swift: https://github.com/ml-explore/mlx-swift (MIT; license included).
- Reference model and tokenizer implementation: https://github.com/ml-explore/mlx-swift-lm and https://github.com/ml-explore/mlx-lm.
- Swift Numerics: https://github.com/apple/swift-numerics (upstream license included).
- Foundation, CryptoKit, Metal, SwiftUI. The repository license governs original project source; third-party notices retained.

No private data, weights, signed binaries or developer provisioning profiles included.
