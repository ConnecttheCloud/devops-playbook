## CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
# Set up environment
uv venv && source .venv/bin/activate
uv pip inst
l -e .

# Run the MCP server
uv run main.py

# Run all tests
uv run pytest

# Run a single test file
uv run pytest tests/test_document.py

# Run a single test by name
uv run pytest tests/test_document.py::TestBinaryDocumentToMarkdown::test_binary_document_to_markdown_with_docx
```

## Architecture

This is an **MCP (Model Context Protocol) server** built with `FastMCP`. It exposes Python functions as tools that AI assistants can call.

### How tools are wired up

1. **Define** a tool function in `tools/<module>.py` using `pydantic.Field` for parameter descriptions.
2. **Register** it in `main.py` by importing the function and calling `mcp.tool()(function_name)`.

`main.py` is the sole entry point — it creates the `FastMCP` instance, registers tools, and calls `mcp.run()`.

### MCP Tool conventions (from README)

Tool docstrings must follow this structure:
- One-line summary on the first line
- Detailed explanation of functionality
- "When to use:" section (and optionally "When not to use:")
- "Examples:" section with `>>> function(args)` / expected output format

Parameters must use `pydantic.Field` with a `description`:
```python
from pydantic import Field

def my_tool(
    param1: str = Field(description="What this parameter does"),
) -> str:
    """One-line summary.

    Detailed explanation.

    When to use:
    - ...

    Examples:
    >>> my_tool("foo")
    "bar"
    """
```

### Existing modules

- `tools/math.py` — `add(a, b)`: example registered tool; shows the expected tool pattern.
- `tools/document.py` — `binary_document_to_markdown(binary_data, file_type)`: converts `.docx`/`.pdf` binary content to markdown using `markitdown`. This is a helper, **not yet registered** as an MCP tool.

### Tests

Tests live in `tests/` and use `pytest`. Fixture files (`.docx`, `.pdf`) are in `tests/fixtures/`. The test class `TestBinaryDocumentToMarkdown` in `tests/test_document.py` demonstrates the fixture-based testing pattern.
