import assert from "node:assert/strict";
import test from "node:test";
import { BeagleClient } from "./beagle-client.js";
import { defineTools } from "./tools/index.js";
import { defineResources } from "./resources.js";

async function withDisabledTools(value: string, run: () => Promise<void>) {
    const previousSurface = process.env.MCP_TOOL_SURFACE;
    process.env.MCP_TOOL_SURFACE = "trusted_full";
    const previous = process.env.MCP_DISABLED_TOOLS;
    process.env.MCP_DISABLED_TOOLS = value;
    try {
        await run();
    } finally {
        if (previousSurface === undefined) delete process.env.MCP_TOOL_SURFACE;
        else process.env.MCP_TOOL_SURFACE = previousSurface;
        if (previous === undefined) delete process.env.MCP_DISABLED_TOOLS;
        else process.env.MCP_DISABLED_TOOLS = previous;
    }
}

test("disabled legacy engine avoids HTTP while combined DreamCycle preserves core", async () => {
    await withDisabledTools(" other_tool, beagle_memory_engine_status ,", async () => {
        const client = new BeagleClient("http://core.invalid");
        const paths: string[] = [];
        const core = { status: "ok", latest_run: { dry_run: true } };
        client.request = async <T>(_method: string, path: string): Promise<T> => {
            paths.push(path);
            assert.equal(path, "/api/exocortex/v1/memory/dreamcycle/status");
            return core as T;
        };
        const tool = defineTools(client).find(tool => tool.name === "beagle_dreamcycle_status");
        assert.ok(tool);
        const result = await tool.handler({}) as { engine: { status: string; reason: string }; core: unknown };
        assert.equal(result.engine.status, "unavailable");
        assert.equal(result.engine.reason, "backend_disabled");
        assert.deepEqual(result.core, core);
        assert.equal(paths.length, 1);
        const resource = defineResources(client).find(resource => resource.uri === "beagle://memory/dreamcycle/status");
        assert.ok(resource);
        assert.deepEqual(await resource.read(), result.engine);
        assert.equal(paths.length, 1);
    });
});

test("enabled engine returns its real response", async () => {
    await withDisabledTools("unrelated_tool", async () => {
        const client = new BeagleClient("http://core.invalid");
        const engine = { status: "ready", runs: [] };
        client.request = async <T>(_method: string, path: string): Promise<T> => {
            assert.equal(path, "/v1/dreamcycle/status");
            return engine as T;
        };
        assert.deepEqual(await client.dreamCycleStatus(), engine);
    });
});

test("enabled engine errors are not mislabeled as disabled", async () => {
    await withDisabledTools("", async () => {
        const client = new BeagleClient("http://core.invalid");
        client.request = async () => { throw new Error("HTTP 401"); };
        await assert.rejects(client.dreamCycleStatus(), /HTTP 401/);
    });
});
