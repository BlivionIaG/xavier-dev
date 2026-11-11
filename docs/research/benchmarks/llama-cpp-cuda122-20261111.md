# llama.cpp on Jetson AGX Xavier: CUDA 12.2 (native build) vs CUDA 11.4 (container), 2026-11-11

Board: AGX Xavier 32 GB, L4T R35.6.5 / JetPack 5.1.7, Ubuntu 20.04, kernel 5.10.216-tegra, **`nvpmodel` = MODE_15W_DESKTOP (ID 7), untouched, NOT MAXN**.
CUDA 12.2.2 toolkit + `cuda-compat-12-2` from `docs/research/cuda-122-install-20261111.md` / ADR 0004. Reproducer:
`scripts/llm/bench_llama_cuda122.sh`. Raw logs (llama-bench output, tegrastats per run, env capture):
`docs/research/benchmarks/llama-cpp-cuda122-20261111/raw/` (`run1` = first full pass, `run2` = full 3-variant pass, `run3` = Gemma 3
pass, `extra` = llama-server test + early fusion-off runs).

## TL;DR

- **Latest llama.cpp master builds and runs on Xavier (sm_72) with the stock gcc 9.4.0 + nvcc 12.2.140 and the compat driver (12020).** No source patches, no
  gcc upgrade, no bisect needed. Build time ~50 min at `-j4` (4 cores online in this power mode). Qwen3-8B and Gemma-3-12B, which the CUDA 11.4 container
  (llama.cpp b3642, Sep 2024) cannot load, run fine.
- **At the same (15 W-mode) clocks, 12.2/b12282 vs 11.4/b3642 is a wash for pp512, and a mixed bag for tg128.** pp512: equal within ~1% at `-fa 0` (3B/7B/14B); with `-fa 1` the new build is
  +5..+6% ahead because the container's FA path costs it 4-5% on pp. tg128: 3B-class +1..+7% (largest with `-fa 1`), but Qwen2.5-7B -5.6..-8.3% and Qwen2.5-14B -5.1..-9.2% in the default build.
  Cause isolated to the new CUDA-graph/op **fusion** path: `GGML_CUDA_DISABLE_FUSION=1` brings 7B/14B to -3.7..+1.1% of the container (`-fa 1`: -0.7%/+1.1%),
  but makes Gemma-3-12B 6-7% *slower*. So fusion is model dependent on this GPU; there is no universal switch.
- **`-DGGML_CUDA_FORCE_MMQ=ON` is bad on Volta/Xavier: pp512 drops ~40%** (e.g. Qwen3-8B 149.6 -> 88.0, 14B 78.2 -> 47.5), tg128 identical. Do not use it.
  (Default build uses dequantize + cuBLAS fp16 tensor-core GEMM for prompt processing; MMQ uses int8 dp4a only on sm_72.)
- Headline (default build, 15 W-mode clocks, `-fa 1`, tg128 / pp512 tok/s): **Qwen3-8B Q4_K_M 9.04 / 151**, with fusion off 9.51 / 152;
  Llama-3.2-3B 19.05 / 356; Qwen2.5-14B 5.02 / 79; Gemma-3-12B 5.77 / 93. These are ~0.66x (tg) and ~0.55x (pp) of the published MAXN numbers, which matches the
  clock ratios (EMC 1331/2133 = 0.62, GPU 675/1377 = 0.49). **A MAXN re-run needs separate user approval (not done).**
- Ceiling: tg is memory-bound; achieved 46-56% of the 85.2 GB/s theoretical EMC bandwidth at 1331 MHz (see analysis).
- llama-server `-np 4 -c 16384` works; 4 concurrent requests give 2.2x aggregate throughput vs 1 (18.9 vs 8.6 tok/s) on Qwen3-8B.

## Method

### Power / clocks (recorded, not changed)
`nvpmodel -q`: `NV Power Mode: MODE_15W_DESKTOP`, ID 7 (plus two harmless `NVPM ERROR ... emc_iso_cap` lines that `nvpmodel -q` prints on this board).
`/etc/nvpmodel.conf` ID 7: CPU cores 0-3 online, CPU max 2188.8 MHz, **GPU MAX_FREQ 670 MHz, EMC MAX_FREQ 1331.2 MHz**; ID 0 (MAXN): GPU unlimited, EMC unlimited.
NVIDIA's table for AGX Xavier lists MAXN = 1377 MHz GPU / 2133 MHz memory, mode 7 = 670 MHz / 1333 MHz, 4 cores
(https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/PlatformPowerAndPerformance/JetsonXavierNxSeriesAndJetsonAgxXavierSeries.html, "NVP Model Clock
Configuration for Jetson AGX Xavier Series" table; fetched 2026-11-11). `jetson_clocks --show` (read only): GPU 318.75-675.75 MHz, EMC 204-1331.2 MHz, devfreq governor active;
`jetson_clocks` itself was never run. During every run, tegrastats (1 s) shows **GR3D 97-99% busy at 668-675 MHz, EMC pinned at 1331 MHz, GPU 51.5-52 C**, GPU rail 6.0-7.3 W
(no thermal throttling; fan on dynamic control).

### Software
- llama.cpp `aa75ff3239f9cc675b081697deda9e1b112345c6` (master, "Tue Nov 10 23:30:14 2026 +0100", `b12270-12-gaa75ff323`; llama-bench prints `build: aa75ff323 (12282)`),
  https://github.com/ggml-org/llama.cpp. ggml 0.29.0.
- Host: gcc 9.4.0-1ubuntu1~20.04.2, nvcc 12.2.140 (`/usr/local/cuda-12.2`), cmake 3.30.5 aarch64 tarball from
  https://github.com/Kitware/CMake/releases/download/v3.30.5/cmake-3.30.5-linux-aarch64.tar.gz in `~/tools` (the brief said `pip install --user cmake`; pip is not installed on this board,
  so the upstream tarball was used instead; apt's 3.16 was not tried). `LD_LIBRARY_PATH=/usr/local/cuda-12.2/compat:/usr/local/cuda-12.2/lib64`, `ldd` confirms `libcuda.so.1` -> compat,
  `libcudart.so.12`, `libcublas.so.12`.
- Baseline: `dustynv/llama_cpp:r35.4.1` (https://hub.docker.com/r/dustynv/llama_cpp), image df9284ffaba7, llama.cpp `build: 1d1ccce6 (3642)`, CUDA 11.4.315, run with
  `docker run --rm --runtime nvidia`. Its llama-bench has `-mmp 0` (no mmap) and `-fa 0|1`.

### Build commands (on the board, `~/llama.cpp-cuda122/`)
```bash
export PATH=$HOME/tools/cmake-3.30.5-linux-aarch64/bin:/usr/local/cuda-12.2/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda-12.2/compat:/usr/local/cuda-12.2/lib64 CUDA_PATH=/usr/local/cuda-12.2
git clone https://github.com/ggml-org/llama.cpp src && git -C src checkout aa75ff323
cmake -S src -B build-default -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=72 \
      -DGGML_NATIVE=OFF -DLLAMA_CURL=OFF -DCMAKE_CUDA_COMPILER=/usr/local/cuda-12.2/bin/nvcc
cmake --build build-default -j4 --target llama-bench llama-server llama-cli          # real 51m45s, user 172m
cmake -S src -B build-mmq ... same flags ... -DGGML_CUDA_FORCE_MMQ=ON               # real 49m28s, user 171m
cmake --build build-mmq -j4 --target llama-bench llama-server llama-cli
```
`free -m` during the default build: ~2.0-2.4 GB used (rest page cache), no memory pressure at `-j4`. Build dirs 458 MB each, source 669 MB; nothing to clean (<5 GB).
cmake notes: "NCCL not found" (single GPU, irrelevant) and "OpenSSL not found, HTTPS disabled" (llama-server HTTPS only); neither matters here.

### Build issues
**None.** gcc 9.4.0 compiles current master (no C++17/20 problem, no `-std` fallback), nvcc 12.2.140 compiles all fattn/mmq template instances for sm_72, and the binary runs on the
compat libcuda (`ggml_cuda_init: found 1 CUDA devices (Total VRAM: 30990 MiB): Xavier, compute capability 7.2, VMM: yes`). The bisect / gcc-10 plan was therefore not needed.
Note `GGML_CUDA_NO_VMM` is a **CMake/compile-time option** (`ggml/CMakeLists.txt:205`, `-DGGML_CUDA_NO_VMM=ON`); setting it as an environment variable (as the brief and
the dnewcome README do) is a no-op in this version (no `getenv` for it in `ggml/src/ggml-cuda`). We did not build a NO_VMM variant; VMM works on this stack (`VMM: yes`) and no load
failures occurred with `-lm none`.

### Models (HF, `/mnt/llm-models`, owner user; page-cache dropped before each run)
| file | source | size |
|---|---|---|
| `Llama-3.2-3B-Instruct-Q4_K_M.gguf` | https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF | 1.87 GiB |
| `qwen2.5-coder-3b-instruct-q4_k_m.gguf` | https://huggingface.co/Qwen/Qwen2.5-Coder-3B-Instruct-GGUF | 1.95 GiB |
| `Qwen3-8B-Q4_K_M.gguf` | https://huggingface.co/Qwen/Qwen3-8B-GGUF | 4.68 GiB |
| `Qwen2.5-7B-Instruct-Q4_K_M.gguf` | https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF | 4.36 GiB |
| `Qwen2.5-14B-Instruct-Q4_K_M.gguf` | https://huggingface.co/bartowski/Qwen2.5-14B-Instruct-GGUF | 8.37 GiB |
| `gemma-3-12b-it-Q4_K_M.gguf` | https://huggingface.co/ggml-org/gemma-3-12b-it-GGUF | 6.79 GiB |

Qwen2.5-7B was added as the like-for-like 8B-class model because the container's b3642 predates Qwen3 and Gemma 3 (`main: error: failed to load model` for both; the
`-v` log with the architecture error was not captured, [INFERENCE] unknown architecture). Qwen3-8B and Gemma-3-12B therefore have no 11.4 baseline.

### Benchmark commands
```bash
# 12.2 builds (default, and FORCE_MMQ; "FUSION off" = same default binary with GGML_CUDA_DISABLE_FUSION=1)
sync; echo 3 | sudo tee /proc/sys/vm/drop_caches
sudo tegrastats --interval 1000 --logfile RUN.tegrastats &
~/llama.cpp-cuda122/build-default/bin/llama-bench -m MODEL.gguf -ngl 99 -fa 0,1 -p 512 -n 128 -r 3 -t 4 -lm none -o md
# 11.4 baseline
docker run --rm --runtime nvidia -v /mnt/llm-models:/models:ro dustynv/llama_cpp:r35.4.1 \
  llama-bench -m /models/MODEL.gguf -ngl 99 -fa 0,1 -p 512 -n 128 -r 3 -t 4 -mmp 0 -o md
```
`-lm none` (= no mmap) is this version's replacement for `--mmap 0`; `-fa` takes on|off|auto, `0,1` still accepted. `-t 4` because only 4 cores are online in this mode.
Results are mean ± std over r=3. The raw 14B container row in `run2` was cut off (the run was interrupted), so 14B container numbers come from `run1`
(`run1`/`run2` default-build numbers agree within 0.5%, so the runs are reproducible); Gemma was (re)run in `run3`.

## Results (tok/s, mean ± std, r=3, board at MODE_15W_DESKTOP clocks)
Cells with `(run1)`/`(run3)` come from that run; the rest from `run2`. `n/a` = container cannot load the model.

### tg128, fa=0

| model | 11.4 container b3642 | 12.2 default | 12.2 default, FUSION off | 12.2 FORCE_MMQ |
|---|---:|---:|---:|---:|
| Llama-3.2-3B Q4_K_M (1.87 GiB) | 17.56 ± 0.05 | 17.79 ± 0.04 | 18.00 ± 0.05 | 17.78 ± 0.04 |
| Qwen2.5-Coder-3B Q4_K_M (1.95 GiB) | 16.95 ± 0.10 | 17.36 ± 0.04 | 17.51 ± 0.06 | 17.32 ± 0.04 |
| Qwen3-8B Q4_K_M (4.68 GiB) | n/a | 8.45 ± 0.01 | 8.85 ± 0.01 | 8.45 ± 0.01 |
| Qwen2.5-7B Q4_K_M (4.36 GiB) | 9.55 ± 0.02 | 8.76 ± 0.01 | 9.20 ± 0.01 | 8.75 ± 0.01 |
| Gemma-3-12B Q4_K_M (6.79 GiB) | n/a | 5.50 ± 0.01 (run3) | 5.15 ± 0.00 (run3) | 5.50 ± 0.00 (run3) |
| Qwen2.5-14B Q4_K_M (8.37 GiB) | 5.23 ± 0.01 (run1) | 4.75 ± 0.00 | 5.05 ± 0.00 | 4.75 ± 0.00 |

### tg128, fa=1

| model | 11.4 container b3642 | 12.2 default | 12.2 default, FUSION off | 12.2 FORCE_MMQ |
|---|---:|---:|---:|---:|
| Llama-3.2-3B Q4_K_M (1.87 GiB) | 17.95 ± 0.03 | 19.05 ± 0.02 | 19.34 ± 0.03 | 19.05 ± 0.01 |
| Qwen2.5-Coder-3B Q4_K_M (1.95 GiB) | 17.54 ± 0.02 | 18.70 ± 0.02 | 18.87 ± 0.01 | 18.66 ± 0.01 |
| Qwen3-8B Q4_K_M (4.68 GiB) | n/a | 9.04 ± 0.00 | 9.51 ± 0.01 | 9.04 ± 0.00 |
| Qwen2.5-7B Q4_K_M (4.36 GiB) | 9.68 ± 0.01 | 9.14 ± 0.00 | 9.61 ± 0.00 | 9.14 ± 0.01 |
| Gemma-3-12B Q4_K_M (6.79 GiB) | n/a | 5.77 ± 0.00 (run3) | 5.38 ± 0.00 (run3) | 5.77 ± 0.00 (run3) |
| Qwen2.5-14B Q4_K_M (8.37 GiB) | 5.29 ± 0.00 (run1) | 5.02 ± 0.00 | 5.35 ± 0.00 | 5.02 ± 0.00 |

### pp512, fa=0

| model | 11.4 container b3642 | 12.2 default | 12.2 default, FUSION off | 12.2 FORCE_MMQ |
|---|---:|---:|---:|---:|
| Llama-3.2-3B Q4_K_M (1.87 GiB) | 351.64 ± 0.96 | 351.32 ± 5.69 | 347.63 ± 6.02 | 207.35 ± 1.54 |
| Qwen2.5-Coder-3B Q4_K_M (1.95 GiB) | 352.30 ± 1.06 | 354.94 ± 5.58 | 351.86 ± 5.66 | 208.03 ± 1.73 |
| Qwen3-8B Q4_K_M (4.68 GiB) | n/a | 149.64 ± 0.93 | 150.13 ± 0.90 | 87.98 ± 0.29 |
| Qwen2.5-7B Q4_K_M (4.36 GiB) | 156.41 ± 0.20 | 158.22 ± 1.11 | 157.37 ± 1.17 | 97.03 ± 0.33 |
| Gemma-3-12B Q4_K_M (6.79 GiB) | n/a | 94.60 ± 0.28 (run3) | 93.54 ± 0.33 (run3) | 57.65 ± 0.09 (run3) |
| Qwen2.5-14B Q4_K_M (8.37 GiB) | 78.61 ± 0.06 | 78.20 ± 0.26 | 77.80 ± 0.27 | 47.50 ± 0.10 |

### pp512, fa=1

| model | 11.4 container b3642 | 12.2 default | 12.2 default, FUSION off | 12.2 FORCE_MMQ |
|---|---:|---:|---:|---:|
| Llama-3.2-3B Q4_K_M (1.87 GiB) | 334.08 ± 0.28 | 355.54 ± 6.16 | 352.40 ± 6.02 | 208.56 ± 1.73 |
| Qwen2.5-Coder-3B Q4_K_M (1.95 GiB) | 334.29 ± 0.27 | 357.36 ± 6.57 | 353.83 ± 6.98 | 209.11 ± 1.59 |
| Qwen3-8B Q4_K_M (4.68 GiB) | n/a | 151.12 ± 1.19 | 151.67 ± 0.75 | 88.38 ± 0.30 |
| Qwen2.5-7B Q4_K_M (4.36 GiB) | 151.32 ± 0.10 | 158.24 ± 1.28 | 157.91 ± 1.24 | 97.17 ± 0.36 |
| Gemma-3-12B Q4_K_M (6.79 GiB) | n/a | 93.11 ± 0.34 (run3) | 92.04 ± 0.18 (run3) | 56.99 ± 0.07 (run3) |
| Qwen2.5-14B Q4_K_M (8.37 GiB) | 75.54 ± 0.05 (run1) | 78.99 ± 0.24 | 78.61 ± 0.19 | 47.80 ± 0.04 |

### tg128 change vs the 11.4 container (and the effect of disabling fusion)
| model | fa | 12.2 default vs 11.4 | 12.2 FUSION off vs 11.4 | FUSION off vs 12.2 default |
|---|---|---:|---:|---:|
| Llama-3.2-3B | 0 / 1 | +1.3% / +6.1% | +2.5% / +7.7% | +1.2% / +1.5% |
| Qwen2.5-Coder-3B | 0 / 1 | +2.4% / +6.6% | +3.3% / +7.6% | +0.9% / +0.9% |
| Qwen2.5-7B | 0 / 1 | -8.3% / -5.6% | -3.7% / -0.7% | +5.0% / +5.1% |
| Qwen2.5-14B | 0 / 1 | -9.2% / -5.1% | -3.4% / +1.1% | +6.3% / +6.6% |
| Qwen3-8B | 0 / 1 | n/a | n/a | +4.7% / +5.2% |
| Gemma-3-12B | 0 / 1 | n/a | n/a | -6.4% / -6.8% |

Diagnostic sweep (Qwen2.5-7B, `-fa 0`, tg128 only, default build; one-off, output not archived): baseline 8.74; `GGML_CUDA_DISABLE_FUSION=1` 9.19; `GGML_CUDA_PDL=0` 8.75;
`GGML_CUDA_DISABLE_GRAPHS=1` 8.69; all three 9.12; container re-run 9.53. So PDL and CUDA graphs are not the cause; fusion costs ~5%. The remaining ~3-4% gap to the container
at `-fa 0` is unexplained ([INFERENCE]: newer mmvq kernel selection / launch config; not investigated, would need nsys/ncu).

### Resource use (tegrastats while llama-bench ran; averages over samples with GR3D > 50%)
| run | GR3D busy | GPU MHz | EMC util | RAM peak (system total, incl. ~1.2 GB idle) | GPU rail |
|---|---:|---:|---:|---:|---:|
| Llama-3.2-3B, 12.2 default | 98% | 675 | 57% | 4.2 GB | 6.4 W |
| Llama-3.2-3B, 11.4 container | 96% | 675 | 58% | 4.7 GB | 6.6 W |
| Qwen3-8B, 12.2 default | 98% | 675 | 63% | 7.0 GB | 6.7 W |
| Qwen3-8B, 12.2 FORCE_MMQ | 99% | 675 | 47% | 6.8 GB | 6.2 W |
| Qwen2.5-7B, 11.4 container | 97% | 675 | 67% | 7.0 GB | 7.2 W |
| Qwen2.5-7B, 12.2 default | 98% | 675 | 61% | 6.6 GB | 6.4 W |
| Gemma-3-12B, 12.2 default | 98% | 675 | 64% | 10.4 GB | 6.7 W |
| Qwen2.5-14B, 11.4 container | 98% | 675 | 70% | 11.3 GB | 7.3 W |
| Qwen2.5-14B, 12.2 default | 99% | 675 | 64% | 10.9 GB | 6.7 W |

EMC util is the average over both pp and tg phases, so it is below the pure-tg figure. The 12.2 build uses slightly less RAM (no mmap: model file is read straight into the GPU
allocation; the container figure reflects its `-mmp 0` too, so the ~0.4 GB difference is runtime/allocator overhead, [INFERENCE]).
tegrastats logs are in `raw/run*/*.tegrastats`.

### llama-server smoke test (Qwen3-8B Q4_K_M, 12.2 default build, `-ngl 99 -np 4 -c 16384 -lm none -t 4`, `raw/extra/server-qwen3-8b.*`)
- Starts, `/health` ok, `n_slots = 4`, `n_ctx_slot = 4096` (16384/4), RAM used 8.9 GB (`free -m`).
- 1 request (96 new tokens): 8.9 tok/s generation (11.2 s wall).
- 4 simultaneous `/completion` requests (96 tokens each): 20.3 s wall, **18.9 tok/s aggregate**, 5.09 tok/s per request. Batching amortizes the weight reads (memory-bound), so
  aggregate throughput is 2.2x single-stream at 4 slots.

## Comparison with published numbers (MAXN, CUDA 11.4)
Source: https://github.com/dnewcome/jetson-llm (README, fetched 2026-11-11; AGX Xavier 32 GB, CUDA 11.4.315, L4T 35.6.4, MAXN, `--threads 8`, `-r 3`):

| model | published pp512 / tg128 (MAXN) | ours, default build, `-fa 0` (15W-mode) | ratio pp / tg | ours `-fa 1`, FUSION off |
|---|---|---|---|---|
| Llama-3.2-3B Q4_K_M | 646 / 27.3 | 351 / 17.8 | 0.54 / 0.65 | 352 / 19.3 |
| Qwen2.5-Coder-3B Q4_K_M | 643 / 27.6 | 355 / 17.4 | 0.55 / 0.63 | 354 / 18.9 |
| Qwen3-8B Q4_K_M | 277 / 13.7 | 150 / 8.45 | 0.54 / 0.62 | 152 / 9.51 |
| Qwen2.5-14B Q4_K_M | 139 / 7.6 | 78.2 / 4.75 | 0.56 / 0.62 | 78.6 / 5.35 |

The ratios track the clocks: pp (compute bound) scales with GPU clock, 675/1377 = 0.49 (observed 0.54-0.56; their GPU may not hold 1377 MHz), tg (bandwidth bound) with
EMC clock, 1331/2133 = 0.62 (observed 0.62-0.65). Our numbers are therefore consistent with theirs, and a MAXN re-run of this 12.2 build would be expected at roughly
Qwen3-8B tg ~14.5-15 (0.62 inverse of 9.0-9.5) and pp ~280-310 [INFERENCE, not measured; needs user approval to switch to MAXN].
Different CPU thread count (8 vs 4) is irrelevant for fully offloaded runs.

## Bandwidth-ceiling analysis
Token generation reads every weight once per token, so tg <= BW / model_bytes. Xavier's memory is 256-bit LPDDR4x ([INFERENCE] from the 136.5 GB/s MAXN spec at 2133 MHz,
which is 256 bit x 2 x 2133 MHz). At the 15 W-mode EMC clock of 1331.2 MHz the **theoretical** peak is 256/8 x 2 x 1.3312 GHz = **85.2 GB/s**. Effective bytes/s from the best measured tg
(model GiB x 1.0737 x tok/s):

| model | best tg (variant) | implied weight read | % of 85.2 GB/s | ceiling at 85.2 GB/s |
|---|---:|---:|---:|---:|
| Llama-3.2-3B (1.87 GiB) | 19.34 (FA, fusion off) | 38.8 GB/s | 46% | 42.4 tok/s |
| Qwen2.5-Coder-3B (1.95 GiB) | 18.87 | 39.5 GB/s | 46% | 40.7 |
| Qwen3-8B (4.68 GiB) | 9.51 | 47.8 GB/s | 56% | 17.0 |
| Qwen2.5-7B (4.36 GiB) | 9.68 (container, FA) | 45.3 GB/s | 53% | 18.2 |
| Gemma-3-12B (6.79 GiB) | 5.77 (FA) | 42.1 GB/s | 49% | 11.7 |
| Qwen2.5-14B (8.37 GiB) | 5.35 (FA, fusion off) | 48.1 GB/s | 56% | 9.5 |

The ~48 GB/s plateau (7-14B) is ~77% of the 62.4 GB/s `bandwidthTest` D2D figure measured on this board in the same power mode
(`docs/research/cuda-122-install-20261111.md`; note CUDA's D2D number counts read+write traffic, [INFERENCE] so pure-read capability is higher, and it is a quick 32 MB test).
At MAXN the research doc's measured D2D is ~110 GB/s (`docs/research/cuda-ceiling-and-volta-port.md`); the published 13.7 tok/s on Qwen3-8B is 68.8 GB/s, i.e. 63% of that and 50% of 136.5 GB/s,
the same fraction as ours here (56% of 85.2). The 3B models sit lower (46%) because per-token launch overhead and attention/KV/lm-head reads are a larger share of a short token.
Conclusion: there is no software headroom of the kind CUDA 12.x was hoped to give; tg on Xavier is DRAM-clock-limited and ~50-56% of theoretical already. The levers are:
(1) MAXN (EMC 2133 MHz, +60% bandwidth, needs approval), (2) smaller quants/models, (3) batching/concurrency (llama-server `-np 4` gave 2.2x aggregate), (4) speculative decoding.
pp is tensor-core GEMM bound at GPU clock; 12.2 default (cuBLAS fp16 TC path) is equal to 11.4 here, so CUDA 12.2 does not improve pp either.

## Verdict for the Omarchy-style OS decision
- A modern CUDA 12.2 userland on the existing L4T 5.10 kernel/driver stack is **fully functional for llama.cpp** on sm_72 and lets us run current model architectures (Qwen3, Gemma 3)
  that the CUDA-11.4 container's b3642 cannot. That is the practical gain of the 12.2 install: **new model support / new llama.cpp**, not speed.
- It is no faster than the 11.4 container in tok/s at equal clocks; do not sell the port on performance. Do not enable `GGML_CUDA_FORCE_MMQ`.
- Practical build recipe is cheap: ~50 min, gcc 9.4 is enough, no patches. A newer distro with gcc 12+ is not required for llama.cpp itself.

## Caveats
- **Not MAXN.** All clocks are MODE_15W_DESKTOP (GPU 675 MHz, EMC 1331 MHz, 4 cores). Absolute numbers are ~0.55-0.65x of the MAXN numbers; only A/B comparisons here are
  like-for-like. No `nvpmodel`/`jetson_clocks` change was made.
- Baseline is llama.cpp b3642 (Sep 2024) vs b12282 (Nov 2026): the A/B mixes CUDA 11.4->12.2 **and** two years of llama.cpp changes; they cannot be separated without building the old
  llama.cpp with 12.2 or the new one with 11.4 (no 11.4 toolkit on the host, only in the container). Fusion/graph findings apply to the new code.
- r=3, std is tiny (<0.1 tok/s except pp on 3B, ~6) because the GPU is clock-pinned; run1 vs run2 differ <=0.5% for the default build. llama-bench pp512/tg128 only (no long-context, no KV quantization sweep, no batch/ubatch sweep).
- Models were not quality-checked; the Qwen2.5 GGUFs are bartowski quants, Qwen3/Coder are Qwen official, Gemma is ggml-org.
- Containers with CUDA 12.2 bind-mounted were not tested (not part of this task); all 12.2 runs are native.
- The `GGML_CUDA_NO_VMM` env var in third-party READMEs does nothing in current llama.cpp; we did not test a compile-time NO_VMM build.
- `run2`'s Gemma files and the 14B container row were truncated by an interrupted run and were replaced/supplemented from `run3`/`run1`; the truncated Gemma files were deleted.

## Board state left behind
`/home/user/llama.cpp-cuda122/{src,build-default,build-mmq,results}` (builds 458 MB each), `~/tools/cmake-3.30.5-linux-aarch64`, models in `/mnt/llm-models` (29 GB, owner user,
`dl.sh`/`dl.log` helper in `~`). Nothing under `/usr/local`, no packages installed, no kernel/boot/power changes, no reboot.
