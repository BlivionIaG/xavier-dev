CUDA_INC ?= /usr/local/cuda-12.6/targets/aarch64-linux/include
CC       ?= gcc
CFLAGS   ?= -std=c11 -O2 -Wall -Wextra -Werror -pthread
LDFLAGS  ?= -ldl -pthread

SONAME   := libnvidia-ml.so.1
TARGET   := build/$(SONAME)
TEST_BIN := build/test_nvml

.PHONY: all clean test install

all: $(TARGET) $(TEST_BIN)

build:
	mkdir -p build

$(TARGET): nvml_xavier.c | build
	$(CC) $(CFLAGS) -fPIC -shared -Wl,-soname,$(SONAME) -I"$(CUDA_INC)" $< -o $@ $(LDFLAGS)
	ln -sf $(SONAME) build/libnvidia-ml.so

$(TEST_BIN): test_nvml.c $(TARGET) | build
	$(CC) $(CFLAGS) -I"$(CUDA_INC)" $< -Lbuild -lnvidia-ml -Wl,-rpath,'$$ORIGIN' -o $@

test: all
	LD_LIBRARY_PATH="$$PWD/build:$${LD_LIBRARY_PATH:-}" ./$(TEST_BIN)
	LD_LIBRARY_PATH="$$PWD/build:$${LD_LIBRARY_PATH:-}" python3 ./test_nvml_py.py

install: $(TARGET)
	install -D -m 0755 $(TARGET) /usr/local/lib/$(SONAME)
	ln -sf $(SONAME) /usr/local/lib/libnvidia-ml.so
	printf '/usr/local/lib\n' > /etc/ld.so.conf.d/90-xavier-nvml.conf
	ldconfig

clean:
	rm -rf build
