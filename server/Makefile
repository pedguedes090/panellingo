.PHONY: dev test lint

dev:
	python -m uvicorn app.entrypoints.api:app --reload --port 8000

test:
	python -m pytest tests -v

lint:
	ruff check src tests
	ruff format --check src tests
