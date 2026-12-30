# Third-party notices

The project did not train the underlying models. No third-party model weights, tokenizer files, packaged MLX binaries, SDKs or signing material are distributed here.

- Qwen Team, Qwen2.5-Coder-14B-Instruct: https://huggingface.co/Qwen/Qwen2.5-Coder-14B-Instruct — upstream Apache-2.0. The tested 4-bit conversion was mlx-community/Qwen2.5-Coder-14B-Instruct-4bit: https://huggingface.co/mlx-community/Qwen2.5-Coder-14B-Instruct-4bit — model card identifies Apache-2.0 and the original model.
- Meta, Muse-Glimmer-1.5-30B: https://huggingface.co/meta-models/Muse-Glimmer-1.5-30B — upstream model card Apache-2.0 plus usage-policy terms. The measured local conversion was lmstudio-community/Muse-Glimmer-1.5-30B-MLX-4bit; https://huggingface.co/lmstudio-community/Muse-Glimmer-1.5-30B-MLX-4bit — the official conversion card labels Apache-2.0 and identifies 4-bit MLX conversion of Muse-Glimmer-1.5-30B-INT4. The exact locally downloaded revision remains unconfirmed. Review the applicable model and converter terms before obtaining it.
- MLX, MLX Swift, MLX C and MLX Swift LM: https://github.com/ml-explore/mlx , https://github.com/ml-explore/mlx-swift , https://github.com/ml-explore/mlx-c , https://github.com/ml-explore/mlx-swift-lm . Their upstream repositories identify MIT licenses. Neither the original model adapters nor MLX source/binaries are distributed; exact original runtime pins remain unverified.
- Apple platform SDKs / Xcode / Swift: use your own installed tools subject to their applicable terms. No Apple binaries or provisioning profiles are included.

The project's own code has no selected license. Third-party licenses do not grant a new license for the owner's project code. The transport example is newly written project code using Apple system APIs; no copied third-party implementation files are included.
