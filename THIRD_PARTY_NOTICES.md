# Third-party notices

This project did not train the underlying model. The six published excerpts are project-local source, not a distribution of third-party weights, source trees, packaged libraries, SDKs or binaries.

- Meta Muse-Glimmer-1.5-30B: https://huggingface.co/meta-models/Muse-Glimmer-1.5-30B . The local measured conversion was identified as lmstudio-community/Muse-Glimmer-1.5-30B-MLX-4bit: https://huggingface.co/lmstudio-community/Muse-Glimmer-1.5-30B-MLX-4bit . Review each upstream model card/license and applicable usage conditions before obtaining it; the repository contains no weights or tokenizer. The exact downloaded model revision is not documented for redistribution here.
- MLX / MLX Swift: https://github.com/ml-explore/mlx and https://github.com/ml-explore/mlx-swift (upstream MIT). The excerpts use the MLX APIs but distribute no upstream MLX code or packages. The allocator implementation is documented at https://github.com/ml-explore/mlx/blob/main/mlx/backend/metal/allocator.cpp ; the exact local dependency revision is not asserted here.
- Apple Swift, Foundation, Darwin, CryptoKit, Apple SDKs / Xcode: use separately installed tools subject to applicable terms. No Apple binary/signing assets are provided.
- Bionic by LM Studio: https://lmstudio.ai/ . The original local application is not distributed and the repository is not an official Meta, MLX, Apple or LM Studio project.
- Local Qwen coding assistance: https://github.com/QwenLM . No Qwen weights are included.

The owner did not select a reuse license for project-local source. Public visibility is not an unrestricted reuse permission. Upstream project terms are separate; their notices do not license this project's materials.
