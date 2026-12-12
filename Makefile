CC ?= cc
FLAGS = -std=c11 -Wall -Wextra -Wpedantic -O2
CORE = src/mini.c src/sim.c src/main.c
APP = build/Mini32.app/Contents
.PHONY: test app demo
test: build/mini32 build/invariants
	./build/invariants
	sh tests/scenarios.sh ./build/mini32

demo: build/mini32
	./build/mini32 --simulate start +1 keep +60 stop

build/mini32: $(CORE) src/mini.h
	mkdir -p build
	$(CC) $(FLAGS) -Werror -DMINI_SIM_ONLY $(CORE) -o $@

app:
	@test "$$(uname -s)" = Darwin || { echo "仅 macOS 支持 app 构建"; exit 2; }
	mkdir -p $(APP)/MacOS
	plutil -lint Info.plist
	cp Info.plist $(APP)/
	xcrun --sdk macosx clang $(FLAGS) -D_DARWIN_C_SOURCE -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -fobjc-arc-exceptions -fblocks $(CORE) src/mac.m -framework AppKit -framework CoreGraphics -framework Foundation -o $(APP)/MacOS/Mini32
	codesign --force --sign - build/Mini32.app
	codesign --verify --strict build/Mini32.app
	sh tests/scenarios.sh ./$(APP)/MacOS/Mini32

build/invariants: tests/invariants.c src/mini.c src/mini.h
	mkdir -p build
	$(CC) $(FLAGS) -Werror tests/invariants.c src/mini.c -o $@

.PHONY: check mac-check
check: test
	@echo "演练一 · 已有实体屏时应拒绝创建"
	@./build/mini32 --simulate physical start
	@echo "演练二 · 未确认时应自动释放"
	@./build/mini32 --simulate start +46
	@echo "演练三 · 手动保留、停止"
	@./build/mini32 --simulate start +1 keep +60 stop
	@echo "Mini32 离线测试通过 · 未访问真实显示器"

mac-check: check
	@test "$$(uname -s)" = Darwin && test "$$(uname -m)" = arm64 || { echo "需要原生 Apple Silicon macOS 环境，未执行只读检查"; exit 2; }
	@$(MAKE) app
	@echo "只读查询当前屏幕，不创建虚拟屏"
	@./$(APP)/MacOS/Mini32 --inspect
	@echo "Mini32 本机构建与只读检查通过 · 实际试屏仍需手动验证"
