import { expect } from "expect";
import * as vscode from "vscode";
import * as common from "./common";

/** Waits until the cursor of the active editor is at [position]. */
async function waitForCursor(position: vscode.Position, timeoutMs = 10000) {
    const deadline = Date.now() + timeoutMs;
    let cursor: vscode.Position | undefined;
    while (Date.now() < deadline) {
        cursor = vscode.window.activeTextEditor?.selection.active;
        if (cursor?.isEqual(position)) {
            return;
        }
        await new Promise((resolve) => setTimeout(resolve, 50));
    }
    throw new Error(
        `Timed out after ${timeoutMs}ms waiting on the cursor; last seen: ${JSON.stringify(cursor)}`,
    );
}

suite("Manual checking", function () {
    this.timeout(30000);

    let t: common.TestContext;
    setup(() => {
        t = new common.TestContext();
    });
    teardown(() => t.dispose());

    test("The commands step through a document and check it", async () => {
        const ext = vscode.extensions.getExtension("rocq-prover.vsrocq")!;
        await ext.activate();
        await t.configure(["proof", "mode"], 0);
        await t.configure(["proof", "cursor", "sticky"], true);

        const doc = await t.openFixture("basic.v");

        await vscode.commands.executeCommand("extension.rocq.stepForward");
        // The end of "Definition foo := True."
        await waitForCursor(new vscode.Position(0, 23));

        await vscode.commands.executeCommand("extension.rocq.stepBackward");
        await waitForCursor(new vscode.Position(0, 0));

        await vscode.commands.executeCommand("extension.rocq.interpretToEnd");
        const diagnostics = await common.waitForDiagnostics(
            doc,
            (d) => d.length > 0,
        );
        expect(diagnostics.length).toBe(1);
        expect(diagnostics[0].message).toContain("zar");
    });
});
