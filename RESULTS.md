# Muse 30B measurements: 31 December 2026

These are sanitized summaries from the owner's laboratory. They are not results obtained by building the published source from a clean checkout.

## Physical four-turn A/B

Same model (MLX INT4), three native ranks, context cap 320, output cap 128, LOW reasoning mode, 52 resident layers on Pro+iPad+iPhone (24+18+10). Air handles management only.

| Turn | Prompt tokens | Reused tokens (candidate) | New tokens (candidate) | Output tokens | TTFT baseline / candidate (s) | First visible text baseline / candidate (s) | Total baseline / candidate (s) | Decode baseline / candidate (tok/s) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 (cold) | 160 | 0 | 160 | 104 | 43.051 / 43.937 | 104.182 / 105.944 | 106.210 / 107.953 | 1.669 / 1.643 |
| 2 | 189 | 160 | 29 | 36 | 12.363 / 4.912 | 33.140 / 25.686 | 35.238 / 27.546 | 1.653 / 1.644 |
| 3 | 164 | 149 | 15 | 45 | 11.740 / 4.519 | 36.422 / 29.373 | 39.512 / 32.692 | 1.660 / 1.651 |
| 4 | 191 | 164 | 27 | 110 | 13.225 / 5.203 | 77.802 / 70.655 | 80.323 / 73.385 | 1.658 / 1.633 |

Both runs reached EOS on all four prompts; all 295 output token IDs matched. Short visible answers: 7, 9, Paris, France (last two rendered in Ukrainian). The candidate reused exact common prompt prefixes and did not retain hidden generated tokens as part of the reused prompt. No transformer layer reloads occurred. Cleanup confirmed strict zero MLX active/cache and associated worker exit/endpoint rollback records. This does not establish that all OS/driver allocations were reclaimed.

The mean warm TTFT improvement (12.442 to 4.878 seconds) concerns the three warm requests only. In this experiment, decode rate remained around 1.64–1.66 tokens/s; overall visible response time continued to be dominated by decode and hidden reasoning. This is not a general 30B benchmark or a claim that the first visible output is below 5 seconds.

## Failed candidate and correction

An earlier 670111 candidate reached 2/4 EOS then stopped under allocation verification. Logical KV tensor bytes did not alone describe MLX Metal allocator footprint: a freed buffer cache could remain until synchronization. In 670112 the verified allocation proof synchronized before checkpoint copy and after commit, checking actual page-aligned deltas against expected values. During the 670112 offset-149 physical transition, iPad cache changed from 7,077,888 B before synchronization to zero afterwards; the measured rank delta of 5,898,240 B matched the expected allocation. No protection was weakened.

Baseline also had an earlier CoreDevice transfer/rename race: the iPad's stage marker was moved to its consumed name while the coordinator still inspected the original filename. Checking the SHA-verified committed marker corrected that race, rather than lowering the RAM safety threshold. Separately, a compact local token decoder was checked against the original tokenizer for 202,048 individual token IDs and 10,008 sequences; the process peak RSS changed from approximately 360 MB to 26.7 MB for the measured decoder operation. This is process RSS, not a directly confirmed increase in usable system memory.

## Reproduction and comparability

Use independent admission for every device and an authenticated cable route; do not lower safeguards to reproduce an observed metric. Numeric checks, current physical memory, thermal state and resource admissions matter more than nominal RAM totals. The baseline and candidate are versioned separately. No independent reproduction, open-ended chat qualification, general quality benchmark, physical SSD byte accounting or DFlash acceleration is claimed.

## Independent repeatability

The second physical 670112 session completed four further replies to EOS (8/8 across two independently started sessions): 6, 12, Berlin and Germany (last two rendered in Ukrainian), with strict-zero cleanup. Its final rollback encountered a phone inventory assertion concerning two dynamically updated candidate telemetry files (PHONE_MUSE_ACTIVE/IDLE) and did not initially restore the default API. The prior signed 670110 builds were subsequently restored, zero active/cache/control/data descriptors verified, and the original local API endpoint recovered. This was controlled recovery, not proof the candidate automatic rollback worked. Therefore successful generation does not establish that the experiment can safely replace the current default. No promotion or automatic rollback reliability claim is made until the candidate fault itself is corrected.

Independent 670112 timings: cold TTFT 44.036 s; three warm TTFTs 4.730, 4.528 and 5.316 s (mean 4.858 s). Exact output token parity was measured in the first matched A/B run, not against the different repeatability prompts.
