PYTHON ?= python3
PYTHONPATH := brain

.PHONY: test eval demo doctor serve serve-stub mcp app build-macos check

test:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m unittest discover -s brain/tests -v

eval:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m antidive_brain.eval_runner

demo:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m antidive_brain.demo

doctor:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m antidive_brain.doctor

serve:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m antidive_brain --mode brain

serve-stub:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m antidive_brain --mode stub

mcp:
	PYTHONPATH=$(PYTHONPATH) $(PYTHON) -m antidive_brain.mcp_server

app:
	./scripts/build_macos_app.sh

build-macos: app

check:
	./scripts/check.sh
