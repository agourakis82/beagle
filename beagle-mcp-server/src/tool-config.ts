/** Runtime tool availability shared by handlers and backend clients. */
export function disabledToolNames(): Set<string> {
    return new Set(
        (process.env.MCP_DISABLED_TOOLS ?? "")
            .split(",")
            .map((name) => name.trim())
            .filter(Boolean),
    );
}

