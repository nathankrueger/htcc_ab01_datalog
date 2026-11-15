# Arduino CLI Makefile for CubeCell HTCC-AB01 — Data Log Sketch
#
# Usage:
#   make                           # compile data_log sketch
#   make upload                    # compile + upload  (auto-attaches USB on WSL)
#   make monitor                   # open serial monitor
#   make clean                     # remove build artifacts
#   make clean-all                 # remove all build artifacts (all sketches + tests)
#   make test                      # run native C unit tests
#   make -C range_test             # compile range test sketch (separate Makefile)
#
# Override defaults on the command line, e.g.:
#   make LORAWAN_REGION=6                # switch to EU868
#   make upload PORT=/dev/ttyUSB1        # use a different serial port
#   make upload USBIPD_BUSID=2-3         # use a different USB bus ID (WSL only)
#   make VERBOSE=1                       # show detailed compilation output

# Load per-node config (if present). CLI overrides still win.
-include node_config.mk

FQBN       = CubeCell:CubeCell:CubeCell-Board-V2
BUILD_DIR  = build/data_log

# ─── Platform detection ──────────────────────────────────────────────────────
UNAME_S := $(shell uname -s)

ifeq ($(UNAME_S),Darwin)
  # macOS: auto-detect USB serial port if not specified
  PORT ?= $(shell ls /dev/cu.usbserial-* /dev/cu.SLAB_USBtoUART /dev/cu.wchusbserial* 2>/dev/null | head -1)
  ifeq ($(PORT),)
    # No device found — set a placeholder that will trigger a helpful error
    PORT = __no_device_found__
  endif
else
  # Linux (including WSL)
  PORT ?= /dev/ttyUSB0
endif

# usbipd bus ID for WSL USB passthrough.  Find yours with:
#   powershell> usbipd list
# The bind step (one-time, see README) must be done before first use.
USBIPD_BUSID ?= 1-2

# Verbose mode — set VERBOSE=1 to see detailed compilation output
VERBOSE ?= 0
VERBOSE_FLAG = $(if $(filter 1,$(VERBOSE)),--verbose,)

# Define lists — values come from node_config.mk; $(if) skips any that are unset
# (the C headers' #ifndef defaults take over for missing values).
STRING_DEFINES  = DEFAULT_NODE_ID LED_ORDER
NUMERIC_DEFINES = LED_BRIGHTNESS DEBUG CMD_DEBUG UPDATE_CFG NODE_VERSION \
    TX_OUTPUT_POWER RX_DUTY_PERCENT_DEFAULT \
    SPREADING_FACTOR_DEFAULT BANDWIDTH_DEFAULT \
    N2G_FREQUENCY_DEFAULT G2N_FREQUENCY_DEFAULT \
    CYCLE_PERIOD_MS BROADCAST_ACK_JITTER_DEFAULT \
    BME280_RATE_SEC_DEFAULT BATT_RATE_SEC_DEFAULT GPS_RATE_SEC_DEFAULT \
    LOW_POWER_TX_ONLY LP_JITTER_MS

# Build -D flags. $(strip) handles trailing whitespace from inline comments.
# $(if) skips any that are unset — the C headers' #ifndef defaults take over.
STRING_DEFS  = $(foreach def,$(STRING_DEFINES),$(if $($(def)),-D$(def)=\"$(strip $($(def)))\"))
NUMERIC_DEFS = $(foreach def,$(NUMERIC_DEFINES),$(if $($(def)),-D$(def)=$(strip $($(def)))))

# Convert SENSORS list (from node_config.mk) to -DSENSOR_XXX=1 flags
SENSOR_DEFS = $(foreach s,$(SENSORS),-DSENSOR_$(shell echo $(s) | tr a-z A-Z)=1)

# GPS uses the only hardware UART — error if debug serial is also requested
ifneq ($(filter gps,$(SENSORS)),)
  ifneq ($(filter 1,$(DEBUG) $(CMD_DEBUG)),)
    $(error GPS sensor uses Serial for UART — DEBUG and CMD_DEBUG must be 0 when gps is in SENSORS)
  endif
  # GPS needs continuous NMEA feeding — can't deep-sleep between samples
  ifneq ($(filter 1,$(LOW_POWER_TX_ONLY)),)
    $(error LOW_POWER_TX_ONLY=1 is incompatible with the gps sensor)
  endif
endif

# WRITE_NODE_ID: one-time write of node ID to EEPROM.
# Usage: make upload WRITE_NODE_ID=ab02
ifdef WRITE_NODE_ID
  STRING_DEFS += -DWRITE_NODE_ID=\"$(WRITE_NODE_ID)\"
endif

ALL_DEFS = $(STRING_DEFS) $(NUMERIC_DEFS) $(SENSOR_DEFS)

# Include path for shared headers (packets.h, etc.)
INCLUDE_FLAGS = -I$(CURDIR)/shared

# Combine into single build properties (one for C, one for C++)
DEFINE_FLAGS = --build-property "compiler.c.extra_flags=$(ALL_DEFS) $(INCLUDE_FLAGS)" \
               --build-property "compiler.cpp.extra_flags=$(ALL_DEFS) $(INCLUDE_FLAGS)"

FQBN_FULL = $(FQBN):LORAWAN_REGION=$(strip $(LORAWAN_REGION)),LORAWAN_RGB=0

.PHONY: all compile upload update monitor ensure-usb clean clean-all test

all: compile

compile:
	arduino-cli compile \
		--fqbn "$(FQBN_FULL)" \
		--build-path "$(BUILD_DIR)" \
		$(VERBOSE_FLAG) \
		$(DEFINE_FLAGS) \
		"data_log/data_log.ino"

ensure-usb:
ifeq ($(UNAME_S),Darwin)
	@# macOS: USB devices work directly — just check if port exists
	@if [ ! -c "$(PORT)" ]; then \
	  echo "ERROR: Serial port not found."; \
	  echo ""; \
	  echo "Available USB serial ports:"; \
	  ls /dev/cu.usbserial-* /dev/cu.SLAB_USBtoUART /dev/cu.wchusbserial* 2>/dev/null || echo "  (none found)"; \
	  echo ""; \
	  echo "Make sure your device is plugged in, then run:"; \
	  echo "  make upload PORT=/dev/cu.usbserial-XXXX"; \
	  exit 1; \
	fi
else
	@# Linux/WSL: attempt usbipd attach if port not found
	@if [ ! -c "$(PORT)" ]; then \
	  echo "$(PORT) not found — running usbipd attach (busid $(USBIPD_BUSID))..."; \
	  powershell.exe -Command "usbipd attach --wsl --busid $(USBIPD_BUSID)" || true; \
	  echo "Waiting for device to appear..."; \
	  for i in 1 2 3 4 5; do \
	    sleep 1; \
	    [ -c "$(PORT)" ] && break; \
	  done; \
	  if [ ! -c "$(PORT)" ]; then \
	    echo "ERROR: $(PORT) still not available."; \
	    echo "  Check that the device is plugged in and bound:"; \
	    echo "    powershell> usbipd list"; \
	    echo "    powershell> usbipd bind --busid $(USBIPD_BUSID) --force"; \
	    exit 1; \
	  fi; \
	fi
endif

upload: compile ensure-usb
	arduino-cli upload \
		--fqbn "$(FQBN_FULL)" \
		--port "$(PORT)" \
		--build-path "$(BUILD_DIR)" \
		$(VERBOSE_FLAG) \
		"data_log/data_log.ino"

update: ensure-usb
	$(MAKE) clean upload UPDATE_CFG=1
	@echo "Config written to EEPROM. Reflashing without UPDATE_CFG..."
	$(MAKE) clean upload UPDATE_CFG=0

monitor: ensure-usb
	arduino-cli monitor \
		--port "$(PORT)" \
		--config baudrate=115200

clean:
	rm -rf "$(BUILD_DIR)"

clean-all:
	rm -rf build
	$(MAKE) -C tests clean

test:
	$(MAKE) -C tests
