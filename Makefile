SHELL := /bin/bash
.DEFAULT_GOAL := all
VIVADO_SETTINGS ?= /home/levlabcukomen/tools/Vivado/2024.1/settings64.sh
JOBS ?= 4
PROJECT_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
BUILD_DIR := $(PROJECT_ROOT)/build
VIVADO_DIR := $(BUILD_DIR)/vivado_rtl_workspace

.PHONY: all project vivado test clean
vivado: all

# Recreate the RTL project and validate its block design.
project:
	@mkdir -p "$(VIVADO_DIR)"
	cd "$(VIVADO_DIR)" && source "$(VIVADO_SETTINGS)" && vivado -mode batch -notrace -source "$(PROJECT_ROOT)/scripts/create_sample_and_hold_project.tcl" -log project.log -journal project.jou

# Recreate the project, synthesize, implement, and export the .bit/.hwh pair.
# Full builds start clean so changed module ports cannot reuse stale IP checkpoints.
all:
	rm -rf "$(VIVADO_DIR)"
	@mkdir -p "$(VIVADO_DIR)"
	cd "$(VIVADO_DIR)" && source "$(VIVADO_SETTINGS)" && vivado -mode batch -notrace -source "$(PROJECT_ROOT)/scripts/vivado_build.tcl" -log build.log -journal build.jou -tclargs --jobs "$(JOBS)"

# Standalone RTL/laser simulations; independent of the hardware build.
test:
	VIVADO_SETTINGS="$(VIVADO_SETTINGS)" bash "$(PROJECT_ROOT)/scripts/test_sample_and_hold_rtl.sh"

clean:
	rm -rf "$(BUILD_DIR)"
