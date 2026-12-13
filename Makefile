CC ?= cc
FLAGS = -std=c11 -Wall -Wextra -Wpedantic -O2
SAN_FLAGS = -fsanitize=address,undefined -fno-sanitize-recover=all
CORE = src/mini.c src/sim.c src/main.c
MAC_FLAGS = -D_DARWIN_C_SOURCE -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -fobjc-arc-exceptions -fblocks
MAC_FRAMEWORKS = -framework AppKit -framework CoreGraphics -framework Foundation -framework ServiceManagement
APP = build/Mini32.app/Contents
.PHONY: test app demo
test: build/mini32 build/invariants
	./build/invariants
	sh tests/scenarios.sh ./build/mini32

demo: build/mini32
	./build/mini32 --simulate ipad +1 keep huawei +1 keep shenzhou +1 keep ipad +1 stop

build/mini32: $(CORE) src/mini.h
	mkdir -p build
	$(CC) $(FLAGS) -Werror -DMINI_SIM_ONLY $(CORE) -o $@

.PHONY: menu-test
menu-test:
	@test "$$(uname -s)" = Darwin || { echo "仅 macOS 支持菜单测试"; exit 2; }
	mkdir -p build
	xcrun --sdk macosx clang $(FLAGS) -Werror $(MAC_FLAGS) src/mini.c tests/menu.m $(MAC_FRAMEWORKS) -o build/menu-test
	./build/menu-test

app:
	@test "$$(uname -s)" = Darwin || { echo "仅 macOS 支持 app 构建"; exit 2; }
	mkdir -p $(APP)/MacOS
	plutil -lint Info.plist
	cp Info.plist $(APP)/
	xcrun --sdk macosx clang $(FLAGS) -Werror $(MAC_FLAGS) $(CORE) src/mac.m $(MAC_FRAMEWORKS) -o $(APP)/MacOS/Mini32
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
	@echo "演练三 · 三档 HiDPI 单选切换，切回已确认的 iPad 后停止"
	@$(MAKE) demo
	@echo "Mini32 离线测试通过 · 未访问真实显示器"

mac-check: check
	@test "$$(uname -s)" = Darwin && test "$$(uname -m)" = arm64 || { echo "需要原生 Apple Silicon macOS 环境，未执行只读检查"; exit 2; }
	@$(MAKE) app
	@echo "只读查询当前屏幕，不创建虚拟屏"
	@./$(APP)/MacOS/Mini32 --inspect
	@echo "Mini32 本机构建与只读检查通过 · 实际试屏仍需手动验证"

.PHONY: sanitize clean
sanitize:
	mkdir -p build
	$(CC) $(FLAGS) -Werror $(SAN_FLAGS) tests/invariants.c src/mini.c -o build/invariants-sanitized
	./build/invariants-sanitized
	$(CC) $(FLAGS) -Werror $(SAN_FLAGS) -DMINI_SIM_ONLY $(CORE) -o build/mini32-sanitized
	sh tests/scenarios.sh ./build/mini32-sanitized
	@if [ "$$(uname -s)" = Darwin ]; then \
		xcrun --sdk macosx clang $(FLAGS) -Werror $(SAN_FLAGS) $(MAC_FLAGS) src/mini.c tests/menu.m $(MAC_FRAMEWORKS) -o build/menu-test-sanitized && \
		./build/menu-test-sanitized; \
	fi

clean:
	rm -rf build
