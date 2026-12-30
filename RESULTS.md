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
| Original measured builds 540002 and 540018 | measured on owner's hardware |
| Clean public Mac build and loopback tests | PASS, 3 tests, 0 failures |
| Public Mac CLI key format and invalid usage | PASS (no keys retained) |
| iPad public source SDK typecheck | PASS (no installation or device run) |
| Actual model code in public package | excluded, provenance/integration not cleared |
| Physical generation from public source | not performed |
| Independent replication on other hardware | not performed |
