# nvcc 12.2 only accepts host compilers up to gcc 12; Arch/ALARM gcc is 16.x. The `gcc12` package
# installs /usr/bin/{gcc,g++}-12. NVCC_CCBIN is read by nvcc; CUDAHOSTCXX by CMake.
export NVCC_CCBIN=/usr/bin/g++-12
export CUDAHOSTCXX=/usr/bin/g++-12
export CUDAARCHS=${CUDAARCHS:-72}
