.PHONY: dev test lint fmt install

install:
	python -m pip install -e ".[dev]"

dev:
	python -m uvicorn panellingo.entrypoints.api:app --reload --port 8000

test:
	python -m pytest tests -v

lint:
	ruff check src tests
	ruff format --check src tests

fmt:
	ruff check --fix src tests
	ruff format src tests
