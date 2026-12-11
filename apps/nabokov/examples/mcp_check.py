"""Talk to `nabokov mcp` with the official MCP Python SDK, a real client.

Usage: python3 mcp_check.py PATH/TO/nabokov
Prints one `ok` or `FAIL` line per check and exits non-zero on failure.
Needs the `mcp` Python package; prints `skip` and exits 0 without it.
"""
import asyncio
import os
import sys
import tempfile

try:
    from mcp import ClientSession, StdioServerParameters
    from mcp.client.stdio import stdio_client
    try:
        from mcp.shared.exceptions import MCPError as McpError  # mcp 2.x
    except ImportError:
        from mcp.shared.exceptions import McpError  # mcp 1.x
except ImportError:
    print("skip mcp_check (the mcp Python package is not installed)")
    sys.exit(0)

failures = 0


def field(obj, *names):
    """Read the first attribute that exists: mcp 1.x uses camelCase, 2.x snake_case."""
    for name in names:
        if hasattr(obj, name):
            return getattr(obj, name)
    raise AttributeError(names[0])


def check(name, condition):
    global failures
    print(("ok   " if condition else "FAIL ") + name)
    if not condition:
        failures += 1


async def main(program):
    db = os.path.join(tempfile.mkdtemp(prefix="nabokov-mcp-"), "n.db")
    params = StdioServerParameters(command=program, args=["mcp", "--db", db])
    async with stdio_client(params) as (read, write):
        async with ClientSession(read, write) as session:
            init = await session.initialize()
            check("mcp initialize names the server", field(init, "server_info", "serverInfo").name == "nabokov")
            tools = await session.list_tools()
            names = [t.name for t in tools.tools]
            check("mcp tools/list has echo", "echo" in names)
            result = await session.call_tool("echo", {"text": "hola"})
            check("mcp echo returns the text", not field(result, "is_error", "isError") and result.content[0].text == "hola")
            try:
                await session.call_tool("no_such_tool", {})
                check("mcp unknown tool is an error", False)
            except McpError as e:
                check("mcp unknown tool is an error", "Unknown tool" in str(e))
            await session.send_ping()
            check("mcp ping", True)


asyncio.run(main(sys.argv[1]))
sys.exit(1 if failures else 0)
