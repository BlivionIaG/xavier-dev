"""AWQ model loader: HuggingFace safetensors → packed W4A16 weights for 1Cat-vLLM kernels."""

import os
import json
import torch
import numpy as np
from typing import Dict, Optional
from pathlib import Path

# Try to import safetensors
try:
    from safetensors import safe_open
    from safetensors.torch import save_file
    HAS_SAFETENSORS = True
except ImportError:
    HAS_SAFETENSORS = False

# Try to import huggingface_hub for model downloads
try:
    from huggingface_hub import snapshot_download
    HAS_HF_HUB = True
except ImportError:
    HAS_HF_HUB = False


class AWQLayer:
    """A single AWQ-quantized linear layer (W4A16).
    
    Attributes:
        qweight: int4 weights packed into int32, shape [out_features, in_features/8]
        scales: fp16 scales, shape [out_features, num_groups]
        qzeros: int4 zero points packed into int32, shape [out_features, num_groups/8]
    """
    def __init__(self, qweight: torch.Tensor, scales: torch.Tensor, qzeros: torch.Tensor,
                 bias: Optional[torch.Tensor] = None):
        self.qweight = qweight  # [out, in/8], int32
        self.scales = scales  # [out, num_groups], fp16
        self.qzeros = qzeros  # [out, num_groups/8], int32
        self.bias = bias  # [out], fp16, optional

    def to(self, device: torch.device) -> "AWQLayer":
        """Move all tensors to device."""
        self.qweight = self.qweight.to(device)
        self.scales = self.scales.to(device)
        self.qzeros = self.qzeros.to(device)
        if self.bias is not None:
            self.bias = self.bias.to(device)
        return self

    def dequantize(self) -> torch.Tensor:
        """Dequantize to fp16 weight matrix (for testing/fallback).

        Each int32 in qweight contains 8 int4 values (packed along the
        in_features dimension). Layout: qweight[i, j] holds 8 consecutive
        int4 weights for in_features indices [j*8, j*8+1, ..., j*8+7].

        Returns: [out_features, in_features] fp16 tensor
        """
        out_features, in_features_packed = self.qweight.shape
        in_features = in_features_packed * 8
        num_groups = self.scales.shape[1]
        group_size = in_features // num_groups

        # Unpack int4 weights from int32.
        # Each int32 → 8 int4 values (one per nibble).
        qw_int8 = self.qweight.to(torch.int8)  # [out, in/8]
        qw = torch.zeros(out_features, in_features, dtype=torch.int8, device=qw_int8.device)
        for nibble in range(8):
            qw[:, nibble::8] = (qw_int8 >> (nibble * 4)) & 0x0F
        # Subtract 8 to convert unsigned int4 [0, 15] → signed int4 [-8, 7]
        qw = qw - 8

        qz_int8 = self.qzeros.to(torch.int8)  # [out, num_groups/8]
        qz = torch.zeros(out_features, num_groups, dtype=torch.int8, device=qz_int8.device)
        for nibble in range(8):
            qz[:, nibble::8] = (qz_int8 >> (nibble * 4)) & 0x0F
        qz = qz - 8

        # Dequantize: weight_fp16 = scale * (qweight - zero)
        # Reshape for broadcasting: [out, num_groups, group_size]
        qw = qw.reshape(out_features, num_groups, group_size)
        scales = self.scales.to(torch.float32)  # [out, num_groups]
        zeros = qz.to(torch.float32)  # [out, num_groups]
        # Broadcast: [out, num_groups, 1]
        w_fp32 = scales.unsqueeze(-1) * (qw.to(torch.float32) - zeros.unsqueeze(-1))
        w_fp16 = w_fp32.reshape(out_features, in_features).to(torch.float16)
        return w_fp16

    @property
    def out_features(self) -> int:
        return self.qweight.shape[0]

    @property
    def in_features(self) -> int:
        return self.qweight.shape[1] * 8


class AWQModel:
    """AWQ-quantized transformer model loaded from HuggingFace.
    
    Stores all layers in a flat dict for efficient GPU access.
    """
    def __init__(self, config, layers: Dict[str, AWQLayer]):
        self.config = config  # ModelConfig
        self.layers = layers  # Dict of layer_name -> AWQLayer

    @classmethod
    def from_hf(cls, model_path: str, config) -> "AWQModel":
        """Load AWQ model from HuggingFace model path.
        
        Args:
            model_path: HuggingFace model ID or local path
            config: ModelConfig with model parameters
        
        Returns:
            AWQModel with all layers loaded into CPU memory
        """
        if not HAS_SAFETENSORS:
            raise ImportError("safetensors required: pip install safetensors")

        # Download model if needed (uses HF cache, no --local-dir)
        if not os.path.isdir(model_path) and HAS_HF_HUB:
            print(f"Downloading {model_path} to HF cache...")
            model_path = snapshot_download(model_path)

        # Find safetensors files
        safetensor_files = sorted(Path(model_path).glob("*.safetensors"))
        if not safetensor_files:
            raise FileNotFoundError(f"No safetensors files found in {model_path}")

        # Load all tensors
        all_tensors = {}
        for sf_file in safetensor_files:
            print(f"Loading {sf_file.name}...")
            with safe_open(str(sf_file), framework="pt") as f:
                for key in f.keys():
                    all_tensors[key] = f.get_tensor(key)

        # Build AWQ layers
        layers = {}
        for key, tensor in all_tensors.items():
            if key.endswith(".qweight"):
                # Find corresponding scales, qzeros, bias
                base = key[:-len(".qweight")]
                scales = all_tensors.get(f"{base}.scales")
                qzeros = all_tensors.get(f"{base}.qzeros")
                bias = all_tensors.get(f"{base}.bias")
                if scales is None or qzeros is None:
                    print(f"WARNING: {base} missing scales or qzeros, skipping")
                    continue
                layers[base] = AWQLayer(tensor, scales, qzeros, bias)

        print(f"Loaded {len(layers)} AWQ layers from {model_path}")
        return cls(config, layers)

    def to(self, device: torch.device) -> "AWQModel":
        """Move all layers to device."""
        for layer in self.layers.values():
            layer.to(device)
        return self

    def get(self, name: str) -> AWQLayer:
        """Get a layer by name (e.g., 'model.layers.0.self_attn.q_proj')."""
        if name not in self.layers:
            raise KeyError(f"Layer {name} not found. Available: {list(self.layers.keys())[:5]}...")
        return self.layers[name]

    def memory_mb(self) -> float:
        """Total memory usage in MB."""
        total_bytes = 0
        for layer in self.layers.values():
            total_bytes += layer.qweight.numel() * layer.qweight.element_size()
            total_bytes += layer.scales.numel() * layer.scales.element_size()
            total_bytes += layer.qzeros.numel() * layer.qzeros.element_size()
            if layer.bias is not None:
                total_bytes += layer.bias.numel() * layer.bias.element_size()
        return total_bytes / (1024 * 1024)


# TODO: Replace dequantize() + PyTorch matmul with direct call to:
#   from xavier_lite.kernels import awq_gemm
#   output = awq_gemm.linear(x, layer.qweight, layer.scales, layer.qzeros, layer.bias)
# This calls the 1Cat-vLLM AWQ kernel (built for sm_72 in Phase 2.1).
# The kernel takes int4 qweight + fp16 scales + int4 qzeros and produces
# fp16 output directly, avoiding the dequantization step.
