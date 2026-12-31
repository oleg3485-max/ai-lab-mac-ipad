# Security and deployment boundaries

Research source only; no production or public endpoint security review is claimed. The full runtime is not included. Do not expose local inference or device-management endpoints to the public internet.

Use freshly scoped distinct per-rank credentials, authenticated device identities, a verified local cable route, independent physical admission, numerical and resource checks, and bounded cancellation and cleanup. An authenticated protocol is not necessarily encrypted; never assume these excerpts are sufficient for network security. Do not disable or bypass model resource guards, platform permissions, memory-pressure, swap, thermal monitoring or signing.

Do not publish raw logs, runtime authorization artifacts, device identifiers, local addresses, signing material, model files, private paths or personal data. Report suspected security problems privately to the repository owner.
