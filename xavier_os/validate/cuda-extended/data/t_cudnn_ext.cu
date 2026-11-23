// t_cudnn_ext.cu - CUDX-29: cuDNN beyond convolution - softmax, activations, pooling and inference batch normalisation.
// Purpose: prove the cuDNN halves that deep-learning stacks actually call (attention softmax, activation layers, pooling,
//   inference batchnorm) against arithmetic computed on the host. SKIP when cuDNN is absent from the selected toolkit.
// Why: CUDX-26 only covers convolution; "cuDNN works" needs the layer set, not one kernel.
// Usage: t_cudnn_ext.cu (no arguments)
// Build: nvcc -arch=sm_72 -O2 -std=c++14 data/t_cudnn_ext.cu -o t_cudnn_ext -lcudnn
#include "cudx.h"
#include <cudnn.h>
#include <cmath>
#include <vector>
#define CD(x) do { cudnnStatus_t s_ = (x); if (s_ != CUDNN_STATUS_SUCCESS) CUDX_FAIL("%s -> cuDNN %d (%s)", #x, (int)s_, cudnnGetErrorString(s_)); } while (0)

static float* to_dev(const std::vector<float>& v) {
  float* p = nullptr;
  CK(cudaMalloc(&p, v.size() * sizeof(float)));
  CK(cudaMemcpy(p, v.data(), v.size() * sizeof(float), cudaMemcpyHostToDevice));
  return p;
}
static std::vector<float> from_dev(const float* p, size_t n) {
  std::vector<float> v(n);
  CK(cudaMemcpy(v.data(), p, n * sizeof(float), cudaMemcpyDeviceToHost));
  return v;
}
static void expect(const char* what, const std::vector<float>& got, const std::vector<float>& want, float tol) {
  for (size_t i = 0; i < want.size(); ++i)
    if (!(std::fabs(got[i] - want[i]) <= tol)) CUDX_FAIL("%s: element %zu = %.9g expected %.9g", what, i, got[i], want[i]);
}

int main() {
  cudx_init("cudnn_ext");
  cudnnHandle_t h;
  CD(cudnnCreate(&h));
  cudx_info("cuDNN %zu", cudnnGetVersion());

  cudnnTensorDescriptor_t x, y, p1;
  CD(cudnnCreateTensorDescriptor(&x));
  CD(cudnnCreateTensorDescriptor(&y));
  CD(cudnnCreateTensorDescriptor(&p1));

  // ---- softmax over the channel dimension: C=2, H=W=2 ---------------------------------------------------------------
  const int C = 2, HW = 4;
  CD(cudnnSetTensor4dDescriptor(x, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, C, 2, 2));
  CD(cudnnSetTensor4dDescriptor(y, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, C, 2, 2));
  std::vector<float> in_s = {0.5f, 1.0f, -0.5f, 2.0f, 1.5f, 0.0f, 0.5f, -1.0f};
  float* dx = to_dev(in_s);
  float* dy = nullptr;
  CK(cudaMalloc(&dy, in_s.size() * sizeof(float)));
  const float one = 1.0f, zero = 0.0f;
  CD(cudnnSoftmaxForward(h, CUDNN_SOFTMAX_ACCURATE, CUDNN_SOFTMAX_MODE_CHANNEL, &one, x, dx, &zero, y, dy));
  std::vector<float> want_s(in_s.size());
  for (int i = 0; i < HW; ++i) {
    const float a = std::exp(in_s[i]), b = std::exp(in_s[HW + i]);
    want_s[i] = a / (a + b);
    want_s[HW + i] = b / (a + b);
  }
  expect("softmax", from_dev(dy, in_s.size()), want_s, 1e-6f);
  cudx_info("softmax channel mode ok");

  // ---- activations ---------------------------------------------------------------------------------------------------
  cudnnActivationDescriptor_t act;
  CD(cudnnCreateActivationDescriptor(&act));
  const float act_in[] = {-2.0f, -0.5f, 0.0f, 0.25f, 1.0f, 3.0f, -1.5f, 0.75f};
  std::vector<float> v_act(act_in, act_in + 8);
  CD(cudnnSetTensor4dDescriptor(x, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, 2, 2, 2));
  CD(cudnnSetTensor4dDescriptor(y, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, 2, 2, 2));
  float* dax = to_dev(v_act);
  float* day = nullptr;
  CK(cudaMalloc(&day, 8 * sizeof(float)));
  struct { cudnnActivationMode_t m; const char* n; float (*f)(float); } modes[] = {
      {CUDNN_ACTIVATION_RELU, "relu", [](float v) { return v > 0 ? v : 0.0f; }},
      {CUDNN_ACTIVATION_SIGMOID, "sigmoid", [](float v) { return 1.0f / (1.0f + std::exp(-v)); }},
      {CUDNN_ACTIVATION_TANH, "tanh", [](float v) { return std::tanh(v); }},
  };
  for (auto& md : modes) {
    CD(cudnnSetActivationDescriptor(act, md.m, CUDNN_NOT_PROPAGATE_NAN, 0.0));
    CD(cudnnActivationForward(h, act, &one, x, dax, &zero, y, day));
    std::vector<float> want(8);
    for (int i = 0; i < 8; ++i) want[i] = md.f(v_act[i]);
    expect(md.n, from_dev(day, 8), want, 1e-6f);
    cudx_info("activation %s ok", md.n);
  }

  // ---- pooling: 4x4 -> 2x2, window 2, stride 2 ------------------------------------------------------------------------
  cudnnPoolingDescriptor_t pool;
  CD(cudnnCreatePoolingDescriptor(&pool));
  CD(cudnnSetTensor4dDescriptor(x, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, 1, 4, 4));
  CD(cudnnSetTensor4dDescriptor(y, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, 1, 2, 2));
  std::vector<float> v_pool(16);
  for (int i = 0; i < 16; ++i) v_pool[i] = float(i);
  float* dpx = to_dev(v_pool);
  float* dpy = nullptr;
  CK(cudaMalloc(&dpy, 4 * sizeof(float)));
  struct { cudnnPoolingMode_t m; const char* n; float want[4]; } pm[] = {
      {CUDNN_POOLING_AVERAGE_COUNT_EXCLUDE_PADDING, "avg", {2.5f, 4.5f, 10.5f, 12.5f}},
      {CUDNN_POOLING_MAX, "max", {5.0f, 7.0f, 13.0f, 15.0f}},
  };
  for (auto& p : pm) {
    CD(cudnnSetPooling2dDescriptor(pool, p.m, CUDNN_NOT_PROPAGATE_NAN, 2, 2, 0, 0, 2, 2));
    CD(cudnnPoolingForward(h, pool, &one, x, dpx, &zero, y, dpy));
    expect(p.n, from_dev(dpy, 4), std::vector<float>(p.want, p.want + 4), 1e-6f);
    cudx_info("pooling %s ok", p.n);
  }

  // ---- inference batch normalisation: per-channel scale/bias/mean/variance --------------------------------------------
  const int BN = 2;
  CD(cudnnSetTensor4dDescriptor(x, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, BN, 2, 2));
  CD(cudnnSetTensor4dDescriptor(y, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, BN, 2, 2));
  CD(cudnnSetTensor4dDescriptor(p1, CUDNN_TENSOR_NCHW, CUDNN_DATA_FLOAT, 1, BN, 1, 1));
  std::vector<float> v_bn = {0.0f, 10.0f, 1.0f, 2.0f, 3.0f, 4.0f, 5.0f, 6.0f};
  const float scale_v[2] = {2.0f, 0.5f}, bias_v[2] = {0.5f, -1.0f}, mean_v[2] = {1.0f, 3.0f}, var_v[2] = {4.0f, 9.0f};
  float *dbx = to_dev(v_bn), *dby = nullptr;
  CK(cudaMalloc(&dby, 8 * sizeof(float)));
  float *dsc = to_dev(std::vector<float>(scale_v, scale_v + 2)), *dbi = to_dev(std::vector<float>(bias_v, bias_v + 2));
  float *dme = to_dev(std::vector<float>(mean_v, mean_v + 2)), *dva = to_dev(std::vector<float>(var_v, var_v + 2));
  const double eps = 1e-5;
  CD(cudnnBatchNormalizationForwardInference(h, CUDNN_BATCHNORM_SPATIAL, &one, &zero, x, dbx, y, dby, p1, dsc, dbi, dme, dva, eps));
  std::vector<float> want_bn(8);
  for (int i = 0; i < 8; ++i) {
    const int c = i / HW;
    want_bn[i] = scale_v[c] * (v_bn[i] - mean_v[c]) / std::sqrt(var_v[c] + (float)eps) + bias_v[c];
  }
  expect("batchnorm", from_dev(dby, 8), want_bn, 1e-5f);
  cudx_info("inference batchnorm ok");

  CK(cudaFree(dx)); CK(cudaFree(dy)); CK(cudaFree(dax)); CK(cudaFree(day)); CK(cudaFree(dpx)); CK(cudaFree(dpy));
  CK(cudaFree(dbx)); CK(cudaFree(dby)); CK(cudaFree(dsc)); CK(cudaFree(dbi)); CK(cudaFree(dme)); CK(cudaFree(dva));
  CD(cudnnDestroyPoolingDescriptor(pool)); CD(cudnnDestroyActivationDescriptor(act));
  CD(cudnnDestroyTensorDescriptor(p1)); CD(cudnnDestroyTensorDescriptor(y)); CD(cudnnDestroyTensorDescriptor(x));
  CD(cudnnDestroy(h));
  cudx_result("PASS", "cuDNN %zu softmax/relu/sigmoid/tanh/avg+max pooling/inference batchnorm match the CPU reference", cudnnGetVersion());
  return 0;
}
