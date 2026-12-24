APP_BUNDLE := build/ETC 桌面开关.app
BIN := $(APP_BUNDLE)/Contents/MacOS/ETCDeskSwitch
PREVIEW_DIR := .build/previews

.PHONY: build test preview doctor run clean clean-preview

build:
	@zsh scripts/build.sh

test:
	@"$(BIN)" --self-test --json | python3 -m json.tool
	@"$(BIN)" --ui-test --json | python3 -m json.tool
	@"$(BIN)" status --json | python3 -m json.tool
	@"$(BIN)" schema --json | python3 -m json.tool
	@"$(BIN)" doctor --json | python3 -m json.tool
	@"$(BIN)" config validate --json | python3 -m json.tool
	@"$(BIN)" profile list --json | python3 -m json.tool
	@"$(BIN)" trigger --dry-run --json | python3 -m json.tool

preview:
	@rm -rf "$(PREVIEW_DIR)"
	@"$(BIN)" render-preview "$(PREVIEW_DIR)/dark" --appearance dark --json | python3 -m json.tool
	@"$(BIN)" render-preview "$(PREVIEW_DIR)/light" --appearance light --json | python3 -m json.tool

doctor:
	@"$(BIN)" doctor --json | python3 -m json.tool

run:
	@pkill -x ETCDeskSwitch || true
	@sleep 0.4
	@open "$(APP_BUNDLE)"

clean-preview:
	@rm -rf "$(PREVIEW_DIR)"

clean:
	@rm -rf build "$(PREVIEW_DIR)"
