#########################
# COMMON COMPILER FLAGS #
#########################

# GNATtest's C parser needs libclang, LLVM, and Clang's builtin headers.

# llvm-config returns Windows-style path on Windows; normalize separators.
LLVM_INCLUDEDIR=$(shell echo $$(llvm-config --includedir) | sed 's/\\/\//g')
LLVM_BINDIR=$(shell llvm-config --bindir | sed 's/\\/\//g')
LLVM_LIBDIR=$(shell echo $$(llvm-config --libdir) | sed 's/\\/\//g')
CLANG_RESOURCE_DIR = $(shell "$(LLVM_BINDIR)/clang" -print-resource-dir | sed 's/\\/\//g')

# The libclang driver library on Windows uses the system "version" API.
CLANG_SYSTEM_LIBS_windows=-lversion
CLANG_SYSTEM_LIBS_linux=
CLANG_SYSTEM_LIBS=$(CLANG_SYSTEM_LIBS_$(HOST_OS))

CLANG_LIBS=\
	$(filter-out %.dll.a, $(wildcard $(LLVM_LIBDIR)/libclang*.a)) \
	$(CLANG_SYSTEM_LIBS)
CLANG_FLAGS=\
        -Wl,--start-group $(CLANG_LIBS) -Wl,--end-group
LLVM_FLAGS=\
        $(shell llvm-config --libs all)
LLVM_SYSTEM_LIBS=\
        $(shell llvm-config --system-libs)
LD_FLAGS=\
        $(shell llvm-config --ldflags) $(CLANG_FLAGS) $(LLVM_FLAGS) \
	$(LLVM_SYSTEM_LIBS)

CXXFLAGS=-I$(LLVM_INCLUDEDIR)
