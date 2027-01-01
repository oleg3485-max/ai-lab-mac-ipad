# AI LAB: local Muse 30B cluster on Mac, iPad and iPhone

> **Gemma 4 Normal (680109/680110):** [verified source reference and physical benchmarks](https://github.com/oleg3485-max/ai-lab-mac-ipad/tree/gemma-normal-680110/gemma-normal). Separate branch; no Max profile or model weights are published. The Muse baseline below remains unchanged.


AI LAB is an experimental local-inference project that distributes a language model across Apple devices. It uses authenticated application-level pipeline parallelism, not a single pooled RAM allocation or a native distributed MLX collective. Bionic provides the local chat/programming interface; the separate AI LAB runtime performs inference.

## Physical hardware and model placement

| Device | Role | Transformer layers |
|---|---|---:|
| MacBook Pro, 24 GiB unified memory | Coordinator; embedding, first pipeline stage, final LM head and sampling | 24 |
| iPad Pro M5 | Second pipeline stage | 18 |
| iPhone 15 Pro Max, A17 Pro | Third pipeline stage | 10 |
| MacBook Air M2, 8 GB | Management and monitoring only; not an inference rank | 0 |
| **Total** | **Three inference ranks** | **52** |

Model: Meta Muse-Glimmer-1.5-30B, local MLX INT4 conversion. The measured profile caps context at 320 tokens and output at 128; LOW reasoning mode is used. Devices retain their own layers and KV data. Resource admission, memory-pressure, thermal and swap monitoring remain active. Each rank must pass independently; nominal summed device RAM is not an allocation limit. No cloud model is used for inference.

## Latest measured baselines (31 December 2026)

- **670110 SSE R1 (GOLDEN STABLE 1.0):** 4/4 completed responses to EOS using the baseline local runtime; prior 8/8 responses over two automatically transitioned sessions. The separately preserved baseline is the rollback version.
- **670112 (experimental KV-prefix candidate):** Two independent physical runs gave 4/4 EOS each (8/8 total). The first run verified 52/52 resident layers, zero transformer-layer reloads, exact output token parity (295/295) for four matched prompts, cleanup and automatic rollback; the second run also verified strict-zero cleanup but did not initially complete rollback because a phone inventory assertion encountered changed candidate telemetry files (PHONE_MUSE_ACTIVE/IDLE). The prior 670110 endpoint was subsequently recovered and verified through a controlled rollback. This candidate is not the default deployment. API tests are not equivalent to independent verification of a Bionic GUI interaction.
- Prefix caching reuses the authenticated exact common prefix of consecutive prompt token IDs. An authenticated per-session lifecycle and verified unanimous commit/fallback protect against incorrect prefix reuse; arbitrary multi-dialogue isolation has not yet been independently qualified. Cold start and steady-state decode rate were not improved in the initial candidate run.

| Metric | Baseline 670110 | KV candidate 670112 |
|---|---:|---:|
| Cold time to first generated token | 43.051 s | 43.937 s |
| Mean of three warm times to first generated token | 12.442 s | 4.878 s |
| Approx. steady-state decode rate | 1.66 tokens/s | 1.64 tokens/s |
| Matched outputs | 4/4 EOS | 4/4 EOS |
| Layer placement | 24+18+10 | 24+18+10 |

The warm TTFT improvement is approximately 60.8%, not a 2.55× improvement in generation speed. Some generated tokens are hidden reasoning, so time to **first visible text** is different and longer. The test corpus is deliberately small; no broad quality, commercial production readiness, independent replication or universal acceleration is claimed.

A second independent candidate run measured cold TTFT 44.036 s and warm TTFT 4.730, 4.528 and 5.316 s (mean 4.858 s), with 4/4 EOS. Exact token parity was measured for the first matched A/B run only.

## Project and provenance

The owner selected hardware, specified the goal and approved experiments. ChatGPT/Dot supported implementation, auditing and documentation; a local Qwen coding model assisted with code proposals that were independently verified rather than accepted blindly. Existing model authors and upstream libraries retain their own rights and credits. The owner did not train the underlying model.

The repository does not ship model weights, tokenizers, credentials, signing assets, local deployment configuration, raw device logs, or internal proprietary application binaries. Review each model and library's applicable license and usage conditions before obtaining them. See THIRD_PARTY_NOTICES.md.

This project currently has no owner-selected reuse license; public access does not grant permission to reuse the owner's code. This release includes six exact source excerpts from the 670112 candidate (see [SOURCE_SCOPE.md](SOURCE_SCOPE.md) and [SHA256SUMS](SHA256SUMS)). Three use only Apple frameworks and passed a local Swift typecheck; three integrate MLX and internal types not supplied here. This is not a complete deployable application and does not contain the GOLDEN 670110 runtime. The earlier [model-free transport example and historical alpha](https://github.com/oleg3485-max/ai-lab-mac-ipad/tree/2bcf298865177425e252bd6b053bf3f1c8bc456b) remain in Git history, not in this release's working tree.
