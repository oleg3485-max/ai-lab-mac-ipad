# Gemma GOLDEN NORMAL MAX — 680141 research snapshot

Experimental local distributed inference, archived separately from the daily GOLDEN NORMAL. Google Gemma 4 26B-A4B Instruct, MLX INT4; MacBook Pro M6 (24 GiB) + iPad Pro M5, 18+12 layers, all 30 resident. No model weights, provisioning keys, private coordinator, raw prompts, credentials, binaries or device-specific identifiers are distributed.

## Physical benchmark

Context 2048 / output cap 1024. A separate 680141 host profile with the 680135 worker generated 952 tokens and reached genuine EOS, at 6.5043 native decode tokens/s. First visible API text 18.584 s, total API 165.473 s. 11,424 remote layer execution hashes, nine independent reference-prefix checks, and strict zero on both nodes at session termination. Normal 680134 (2048/512) had independently passed 105 coding checks. The composed 680135 practical code passed 415/415 independent checks; this is a distinct test, not the long response. See `benchmark.json`.

The 2560/1024 candidate terminated at TOKEN_LIMIT; 3072/1024 did not achieve a full physical PASS. No everyday COMFORT stability or 4096 claim. These are project-specific measurements rather than Geekbench scores. The experimental MAX is not the everyday default.

## Source excerpts

The `source` directory includes selected Swift code from the validated 680135 worker/680141 host snapshot and the modified upstream MLX quantized reference implementation. The exact numerical, scoped-dispatch and authenticated transport protections remain in these excerpts. They are not a turnkey installation; a separate coordinator, legal weights and compatible signing/build environment are required. The earlier 680122 source and upstream MIT/Apache notices remain in `gemma-max/` on this branch. See the upstream Apple MLX/MLX Swift and Google Gemma model terms. This branch is an archival record, not a replacement for the daily configuration.
