for fn in xavier_fa_forward_dropout_gqa xavier_fa_forward_dropout_gqa_device; do
  grep -q "extern \"C\" cudaError_t $fn(" "$KERNELS/forward.cu" && grep -q "$fn(" "$KERNELS/xavier_flash.h" ||
    die "forward.cu or xavier_flash.h does not define/declare $fn"
done
for fn in xavier_fa_backward_dropout_gqa xavier_fa_backward_dropout_gqa_device; do
  grep -q "extern \"C\" cudaError_t $fn(" "$KERNELS/backward.cu" && grep -q "$fn(" "$KERNELS/xavier_flash.h" ||
    die "backward.cu or xavier_flash.h does not define/declare $fn"
done