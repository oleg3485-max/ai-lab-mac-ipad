# AI LAB: Mac + iPad

A small experimental project exploring pipeline-style language-model computation across a MacBook Pro and an iPad connected by cable. It reports results from physical devices, rather than treating their memory as one pooled allocation.

## How this project was built

I wanted to find out whether my iPad could run part of a language model alongside my MacBook Pro. I did not write the project code by hand. I described the goal in everyday language, chose which devices to use, shared test results, and approved experiments.

I used ChatGPT to discuss the design, interpret logs, and prepare instructions. A local AI coding agent I call Dot wrote and revised the project code, ran tests on my devices, and collected the results. AI tools also helped prepare this documentation.

The project uses existing models and libraries. I did not train the underlying models. Their authors and licenses are listed separately. The measurements below come from my own hardware setup. I welcome independent attempts to reproduce them.

## Experimental architecture

For Muse 30B build 540018, the Mac handled embeddings, layers 0–39 (4 resident, 36 streamed), and the final output head. The iPad held layers 40–51 (12 resident). Each device maintained its own KV cache. Activations and decisions traveled over one authenticated application-level TCP connection. This is not a native MLX collective or pooled unified RAM.

    token -> Mac embedding -> Mac L0–39 -> TCP -> iPad L40–51
               ^                                     |
               +------- next token <- Mac head <- TCP

### Observed configurations

| Model | Build | Placement | Result |
|---|---|---|---|
| Qwen2.5-Coder-14B-Instruct 4-bit | 540002 | 24+24 of 48 layers, context 512 | Short arithmetic response 42, EOS; about 8.23 decode tokens/s |
| Muse-Glimmer-1.5-30B MLX 4-bit | 540018 | 40+12 of 52 layers, context cap 20 | 16 raw-completion tokens, 0.10388 decode tokens/s; stopped at limit, no EOS |
| Muse-Glimmer-1.5-30B MLX 4-bit | 540022 CAP28 | 40+12 of 52 layers; 28+12 resident, 12 Mac layers streamed | 16 raw-completion tokens, 0.24462 decode tokens/s; stopped at limit, no EOS |
| Muse-Glimmer-1.5-30B MLX 4-bit | 540023 | 40+12 of 52 layers; 171-token official chat-template prefix | First token ID 328 matched an independent full-prefix reference; one-token limit, no EOS |

The Muse prompt was `6*7=`. Exact generated text:

    42
    6*8=48
    6*9=54
    6*

The Coder result was a very short example and must not be extrapolated to long generations. The two configurations are different models and cannot be compared for speed directly.

### Subsequent physical results (30 December 2026)

The 540021/540022 residency series used the same arithmetic prompt and 16 output tokens. Four successive Mac resident-layer caps (16, 20, 24 and 28) passed. At CAP28, 40 transformer layers were resident across the two devices (28 Mac, 12 iPad), with 12 streamed on the Mac. The observed decode rate was 0.244618 tokens/s, approximately 2.355× the 540018 baseline in these configurations; this is not an isolated causal measurement. Both devices reported zero MLX active/cache after cleanup.

Build 540023 then completed a fresh 52/52-layer prefill of a new 171-token chat-template prefix on the two devices. All 104 KV arrays, 202,048 logits, and 6,708 attention check records passed the prescribed numerical checks. The first generated token was ID 328 (` to`), matching the independent reference. The Mac measured 158.91 s for the validated first-token step after residency preparation; iPad validated mathematical operations accounted for 134.75 s. This is a validation-mode result, not a practical chat speed benchmark. The run deliberately stopped at one token without EOS; a complete natural-language response and sustained chat decode have **not** yet been demonstrated in this build. See RESULTS.md for the performance series and validation details.

## Failures and limits

Build 540016 stopped before MODEL_GO although transport probing completed. Build 540017 reached MODEL_GO, then stopped during weight residency preparation under resource protection; no generation occurred. Swap growth was observed after the stop, but its precise cause is not established. Build 540018 was the first recorded uninterrupted Muse dual-device result in this project. It used per-descriptor F_NOCACHE and fewer resident Mac layers; that combination does not establish a causal effect of either change alone.

No independent replication is claimed. The results do not establish a world first, universal speedup, production readiness, pooled physical memory, or native distributed MLX collective. See RESULTS.md.

## Release scope

This alpha contains the documented experimental baseline and a newly written, model-free Swift transport demonstration: a Mac command-line client, an iPad SwiftUI listener, and shared authenticated framing code. The synthetic calculation sends [2, 4], adds [1, 2], and returns [3, 6]. This is not a language-model forward. The Mac package built and passed three loopback tests from a clean copy; the iPad source passed SDK typechecking, but has not been installed or run on physical hardware. Original architecture-specific model code is excluded because its complete provenance and portable integration have not been independently cleared. No model weights, original device-management controller, credentials, raw logs, signing assets, or private laboratory history are included. The demonstration is not equivalent to the original measured binaries; see SETUP.md for the reproduction limits.

The project owner has not selected a reuse license for the project's own materials. No permission to reuse them is granted here. Third-party model and library terms are separate.
