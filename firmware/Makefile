# firmware/Makefile -- host validation build + STM32F334 cross build
#
#   make host     portable core + switching plant simulator (gcc, runs on PC)
#   make run      build and run the host test
#   make arm      cross-compile for STM32F334 (needs STM32CubeF3, see README)

CC      := gcc
BUILD   := build
CORE    := core
PORT    := port
INC     := -I$(CORE) -I$(PORT)

CFLAGS  := -O2 -std=c99 -Wall -Wextra -Wno-unused-parameter $(INC)
LDFLAGS := -lm

HOST_SRC := $(CORE)/fsbb_ctrl.c $(CORE)/can_protocol.c $(CORE)/app.c \
            $(PORT)/host/host_board.c test/host_main.c

.PHONY: host run clean arm

host: $(BUILD)/fsbb_host

$(BUILD)/fsbb_host: $(HOST_SRC) | $(BUILD)
	$(CC) $(CFLAGS) -o $@ $(HOST_SRC) $(LDFLAGS)

$(BUILD):
	mkdir -p $(BUILD)

run: host
	./$(BUILD)/fsbb_host $(BUILD)/host_run.csv

clean:
	rm -rf $(BUILD)

# ---- STM32F334 cross build ---------------------------------------------
# Point CUBEF3 at a checkout of STM32CubeF3 (the F334 Discovery examples
# in refs/firmware/STM32CubeF3 are enough).  See port/stm32f334/README.md.
CUBEF3   ?= ../../refs/firmware/STM32CubeF3
ARM_CC   := arm-none-eabi-gcc
ARM_OBJ  := $(BUILD)/arm
F334_INC := -I$(CUBEF3)/Drivers/STM32F3xx_HAL_Driver/Inc \
            -I$(CUBEF3)/Drivers/CMSIS/Device/ST/STM32F3xx/Include \
            -I$(CUBEF3)/Drivers/CMSIS/Include

ARM_SRC  := $(CORE)/fsbb_ctrl.c $(CORE)/can_protocol.c $(CORE)/app.c \
            $(PORT)/stm32f334/board_stm32f334.c $(PORT)/stm32f334/main.c

ARM_CFLAGS := -mcpu=cortex-m4 -mthumb -O2 -std=c99 -Wall \
              -DSTM32F334x8 -DUSE_HAL_DRIVER $(INC) $(F334_INC) \
              -ffunction-sections -fdata-sections

arm:
	@test -f $(CUBEF3)/Drivers/CMSIS/Include/core_cm4.h || \
	  { echo "STM32CubeF3 not found at $(CUBEF3); set CUBEF3=..."; exit 1; }
	mkdir -p $(ARM_OBJ)
	@for f in $(ARM_SRC); do \
	  $(ARM_CC) $(ARM_CFLAGS) -c $$f -o $(ARM_OBJ)/$$(basename $$f .c).o || exit 1; \
	done
	@echo "objects in $(ARM_OBJ); link with your board startup/linker script."
