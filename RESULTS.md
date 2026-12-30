# Experimental results

These are sanitized summaries of completed physical experiments, not a fresh run of the public package.

| Metric | Coder 540002 | Muse 540018 |
|---|---:|---:|
| Physical devices | MacBook Pro (24 GiB), iPad Pro M5 | Same |
| Layer placement | 24+24 of 48 | 40+12 of 52 |
| Context cap | 512 | 20 |
| Output tokens | 2 (19, 17) | 16 |
| Stop | EOS | token limit, no EOS |
| Mac time to first token | 0.417501 s | 10.695691 s from forward start |
| Mac decode rate | 8.229631 tok/s | 0.103877 tok/s |
| End-to-end measured generation | 0.669483 s | 155.096645 s |
| Rate including first token | not reported here | 0.103161 tok/s |
| MLX active/cache at cleanup | 0/0 both devices | 0/0 both devices |
| Physical result | PASS | PASS |

Coder had two consecutive requests with the same weights. This table reports the short arithmetic example, not a general benchmark. The numerical reference separately compared 152,064 values, with max absolute error 0.0234375 for the reported reference and 0.03125 in the cached-decode comparison.

Muse used one authenticated application-level TCP channel and a 100/100 physical transport gate before model admission. Both logs agreed on these 16 token IDs: 3763, 198, 34, 22, 36, 41, 2768, 198, 34, 22, 37, 41, 5179, 198, 34, 22. 1,696 numerical checks were recorded (1,312 Pro, 384 iPad); 32 arrays of 202,048 logits. Maximum logits discrepancy 0.001862764; per-device maximum over all recorded checks 0.003961563 / 0.007595062. The raw text continued the arithmetic pattern, rather than answering a chat prompt. No EOS was observed.

Reported timing refers to forward-generation steps, not model download or installation. TTFT is time from forward start; decode rate excludes the first token. Observed Muse peak MLX bytes: 1,421,709,324 / 3,327,352,844. Max sampled process footprints 1,844,463,632 / 3,383,987,248 B. These allocator and process metrics are not pooled memory. Process disk accounting averaged 8,208,529,818 bytes per token on Pro versus logical 10,557,737,632 bytes. iPad disk bytes unknown. Sampled swap remained unchanged during 540018. 540017 stopped before forward after resource protection; measured swap increased by 8.25 MiB/528 pages after stop; exact triggering sample unavailable.

Comparison to historical V53 R28 is observational, not an isolated iPad experiment or controlled causal result. The settings and models are not interchangeable. New timings must not be merged into either baseline.

| Reproduction check | Status |
|---|---|
| Original measured builds 540002, 540018, 540021, 540022 and 540023 | measured on owner's hardware |
| Clean public Mac build and loopback tests | PASS, 3 tests, 0 failures |
| Public Mac CLI key format and invalid usage | PASS (no keys retained) |
| iPad public source SDK typecheck | PASS (no installation or device run) |
| Actual model code in public package | excluded, provenance/integration not cleared |
| Physical generation from public source | not performed |
| Independent replication on other hardware | not performed |

## Subsequent Muse residency series (540021 and 540022)

Four independent physical sessions used 40 Mac layers and 12 iPad layers, the same raw-completion prompt `6*7=`, and 16 output tokens. Each session passed 1,696 numerical checks; none reached EOS. All four ended with MLX active/cache reported as 0/0 on both devices, unchanged sampled swap, and confirmed cleanup. The iPad retained its 12 assigned layers throughout each session.

| Build | Mac resident | Mac streamed | Decode tok/s | Decode s/token | Mac TTFT (s) | Measured Mac disk GiB/token | Logical stream GiB/token |
|---|---:|---:|---:|---:|---:|---:|---:|
| 540021 CAP16 | 16 | 24 | 0.148177 | 6.749 | 7.555 | 6.801 | 6.790 |
| 540022 CAP20 | 20 | 20 | 0.168052 | 5.951 | 6.688 | 5.785 | 5.776 |
| 540022 CAP24 | 24 | 16 | 0.198961 | 5.026 | 5.264 | 4.772 | 4.761 |
| 540022 CAP28 | 28 | 12 | 0.244617876 | 4.088 | 4.281 | 3.756 | 3.747 |

CAP28: 40 total resident layers, 12 streamed. Peak recorded MLX allocations were 7,958,237,196 B (Mac) and 3,327,352,844 B (iPad); sampled process footprints were 8,391,514,616 B and 3,387,690,008 B. The rates above are raw arithmetic-completion measurements, not general chat benchmarks. The observed improvement relative to 540018 is approximately 2.355×; different residency and controller configurations prevent a claim that one change alone caused it. Physical process disk accounting and logical bytes are distinct measurements, not a proof of device-level SSD throughput.

## First natural chat-template prefix validation (540023)

A fresh 171-token prefix, produced by the model's official chat template for a new Ukrainian question about backups, was processed on Mac+iPad. The Mac held 28 resident and streamed 12 of its assigned 40 layers. The iPad held all 12 assigned layers. The independent full-prefix numerical reference had been generated separately; this physical run was not a replay of saved intermediate hidden states.

| Check | Physical result |
|---|---|
| Dual layer forward | 52/52 PASS |
| Transport before model admission | 100 bidirectional FP32 exchanges PASS |
| KV arrays checked | 104 (80 Mac, 24 iPad) PASS |
| All logits checked on Mac | 202,048 PASS |
| Recorded attention checks | 6,708 (5,160 Mac, 1,548 iPad) PASS |
| First token | ID 328, text fragment ` to`; matched independent reference |
| First-token validation step on Mac after residency | 158.913686 s |
| iPad validated mathematical operations | 134.752908 s |
| Finish | TOKEN_LIMIT (one generated token); EOS false |
| Cleanup | strict zero, processes absent and ports free |

This establishes first-token numerical parity on a longer, previously untested chat-template prefix, not a completed natural-language answer. No continuous chat decode rate is reported for a one-token test, and the attention checks were part of the validation execution. The public model-free transport demonstration remains separate; it does not reproduce this language-model result.
