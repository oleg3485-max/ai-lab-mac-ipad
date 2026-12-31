# Source scope and reproducibility

This repository publishes six unmodified, project-local Swift source excerpts from candidate build **670112**, with exact SHA-256 recorded in SHA256SUMS. They were supplied by the actual laboratory build tree. They were implemented with AI coding assistance and reviewed in the laboratory workflow. They are not a reimplementation of the measured code.

| File | Purpose | Public verification |
|---|---|---|
| MuseKVAllocationProof.swift | 16 KiB allocator page math and exact active/cache verification | SHA match; Swift typecheck |
| MuseKVTransaction.swift | Canonical token hashes and rank-authenticated proposal/vote/commit | SHA match; Swift typecheck |
| MuseKVPromptProof.swift | Prompt token validation and model-template identity pin | SHA match; Swift typecheck |
| MuseKVCheckpoint.swift | MLX KV prefix copy, shape/precision and prospective resource checks | SHA match; excerpt only |
| MuseKVRankLifecycle.swift | Rank-local prompt-cache lifecycle, prepare/apply/close | SHA match; excerpt only |
| MuseKVCommitCheck.swift | MLX synchronization and allocation invariant logging | SHA match; excerpt only |

The first three files can be source-typechecked on a compatible Apple Mac with an Xcode toolchain:

    xcrun swiftc -typecheck Source/MuseKV670112/MuseKVAllocationProof.swift Source/MuseKV670112/MuseKVTransaction.swift Source/MuseKV670112/MuseKVPromptProof.swift
    shasum -a 256 -c SHA256SUMS

That typecheck passed on MacBook Air. It does not execute inference, validate the broader security envelope, or reproduce the physical benchmarks.

The other three files rely on MLX plus project-internal `MuseDual.sync` and `MuseChatLayerMath.Cache`; those types, model loader, Bionic API integration, transport endpoints, deployment scripts, model weights, tokenizer, physical safety controller, and signed native apps are not included. Do not stub out guards or substitute unverified dependencies to make a hardware run succeed. The exact upstream runtime dependency revision is not asserted for redistribution here. The template hash is a content identity pin; it is not an API key.

The transaction helper's single-key convenience initializer is not a recommended deployment configuration. The measured candidate used distinct per-rank keys and separate authenticated transport identities under an independently checked runtime; required protections cannot be inferred from these excerpts in isolation. No security audit of a standalone service is claimed.

The actual physical results refer to the full laboratory system, not to this incomplete source snapshot. It would be inaccurate to advertise this as an installable local inference application. The stable 670110 GOLDEN runtime was retained locally and has not been published in this snapshot. No owner-selected reuse license exists; upstream terms remain separate.
