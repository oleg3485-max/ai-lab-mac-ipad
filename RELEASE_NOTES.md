# v0.1.0-alpha.1 (experimental pre-release)

A first experimental release documenting physical Mac+iPad pipeline-style LLM computation. The owner initiated the project, chose hardware and approved experiments; ChatGPT/Dot and other AI tools helped implement, test and document it. Existing model and library authors retain their own credit and license terms.

Original measurements: Coder14B build 540002 produced 42 with EOS on a short 24+24-layer example, approximately 8.23 decode tok/s. Muse 30B build 540018 completed 16 raw-completion tokens with custom 40+12 pipeline placement, 1,696 numerical checks and zero reported MLX active/cache at cleanup. It stopped at the token limit, not EOS. Earlier stops and methodology are documented in RESULTS.md. No independent replication, universal acceleration or production readiness is claimed.

Includes a newly written, model-free Swift Mac CLI and iPad SwiftUI transport example with a shared library. Clean Mac build and 3 loopback tests passed; the iPad source passed SDK typechecking, not a physical run. The two architecture-specific model implementations, weights and original device-control infrastructure are excluded. This does not reproduce the original language-model measurements. No reuse license was selected for the owner's code.
