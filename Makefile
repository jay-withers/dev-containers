.DEFAULT_GOAL := help

.PHONY: help install lint test build build-python-app build-python-app-builder build-dotnet-app build-dotnet-app-builder build-node-app build-node-app-builder build-placeholder smoke-test prune-packages scan-images

KEEP ?= 10
PR_MAX_AGE_DAYS ?= 7
DRY_RUN ?= true
TAG ?= latest
PLATFORMS ?= linux/amd64 linux/arm64
# smoke-test: default to every image in images/, and skip the architecture
# assertion (which only makes sense when a specific arch was built for).
IMAGES ?=
ARCH ?=

help: ## Show this help
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

install: ## Install mise tools and the pre-commit git hooks
	mise install
	pre-commit install

lint: ## Run all pre-commit hooks against every file
	pre-commit run --all-files

test: ## Run the script tests (no network or credentials needed)
	./scripts/test-prune-packages.sh

build: build-python-app build-python-app-builder build-dotnet-app build-dotnet-app-builder build-node-app build-node-app-builder build-placeholder ## Build all images locally

build-python-app: ## Build the python-app runtime image
	docker build -t python-app images/python-app

build-python-app-builder: build-python-app ## Build the python-app-builder image (FROM python-app)
	docker build --build-arg BASE_IMAGE=python-app -t python-app-builder images/python-app-builder

build-dotnet-app: ## Build the dotnet-app runtime image
	docker build -t dotnet-app images/dotnet-app

build-dotnet-app-builder: build-dotnet-app ## Build the dotnet-app-builder image (FROM dotnet-app)
	docker build --build-arg BASE_IMAGE=dotnet-app -t dotnet-app-builder images/dotnet-app-builder

build-node-app: ## Build the node-app runtime image
	docker build -t node-app images/node-app

build-node-app-builder: build-node-app ## Build the node-app-builder image (FROM node-app)
	docker build --build-arg BASE_IMAGE=node-app -t node-app-builder images/node-app-builder

build-placeholder: ## Build the placeholder app image
	docker build -t placeholder images/placeholder

smoke-test: ## Run each image's smoke tests (images/<name>/smoke-tests) against the locally built images (args: IMAGES, ARCH)
	IMAGES="$(IMAGES)" ARCH="$(ARCH)" ./scripts/smoke-test.sh

prune-packages: ## Prune old image versions from GHCR (args: KEEP, PR_MAX_AGE_DAYS, DRY_RUN - defaults to a dry run)
	KEEP="$(KEEP)" PR_MAX_AGE_DAYS="$(PR_MAX_AGE_DAYS)" DRY_RUN="$(DRY_RUN)" ./scripts/prune-packages.sh

scan-images: ## Report vulnerabilities in the published images (args: TAG, PLATFORMS)
	TAG="$(TAG)" PLATFORMS="$(PLATFORMS)" ./scripts/scan-images.sh
