all: build run

build:
	mkdir -p obj
	gprbuild -P lst_scheduler.gpr

run: build
	./obj/main

# Randomised comparison with an independent LST simulation (seed 1337)
check:
	mkdir -p obj
	gnatmake -gnat2022 -gnata -D obj -o obj/check_lst check_lst.adb
	./obj/check_lst

clean:
	rm -rf obj

.PHONY: all build run clean check
