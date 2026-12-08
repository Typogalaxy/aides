# MLX Swift LM snapshot for Aides

This package contains the unmodified `MLXLMCommon`, `MLXLLM`, and `MLXVLM`
source directories from [MLX Swift LM PR #870](https://github.com/ml-explore/mlx-swift-lm/pull/870)
at revision `c944f3c7dff879844967e737857c3d81d886331f`. Its manifest exposes the
three products consumed by Aides. The upstream MIT license and acknowledgments
are included.

Aides uses this snapshot so a clean build can reproduce the verified Qwen4
implementation after the upstream draft branch is rewritten. Once Qwen4 support
ships in a tagged MLX Swift LM release, replace the local dependency with that
tag, update `Package.resolved`, and verify offline text, vision, long contexts,
and the packaged App Server before removing this directory.
