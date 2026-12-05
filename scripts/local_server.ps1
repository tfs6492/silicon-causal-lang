# Load the local model in LM Studio and start its OpenAI-compatible server.
#
#   powershell -File scripts/local_server.ps1
#   python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_v1 --models qwen4-35b-a3b
#
# Model: unsloth/Qwen4-35B-A3B-GGUF, UD-Q4_K_M (two files, 32.8 GB), hard-linked from the
# Hugging Face cache into ~/.lmstudio/models/unsloth/Qwen4-35B-A3B-GGUF (no second copy on disk).
#
# Settings measured on 2026-12-05 (RTX 4090 24 GB, 32 GB RAM): the file does not fit in VRAM,
# so 90% of the layers go to the GPU (~22 GB used), the rest to CPU. Speed on real-student
# pages, 4 parallel requests, short test of turn-1 pages: ~1.4 s/request at --gpu 0.9, 1.75 s
# at 0.8, 3.95 s at 0.55. Full production runs (all four turns) averaged ~1.7 s/request
# (~2.2 h per 4,548-request run): ~1 s in turn 1 rising to ~2.4 s in turn 4.
# --parallel must be >= concurrency.local in config/models.yaml; the identifier must equal
# model_id there. Thinking is switched off per request (reasoning_effort = "none").
# No sampling parameters are sent by the adapter: the server's own defaults apply.
# (no $ErrorActionPreference = "Stop": lms writes progress to stderr, which Windows PowerShell 5.1 treats as an error)
lms unload --all *> $null
lms load "qwen4-35b-a3b@q4_k_m" --gpu 0.9 -c 24576 --parallel 4 --identifier qwen4-35b-a3b-q4km --yes
lms server start --port 1234
lms ps
