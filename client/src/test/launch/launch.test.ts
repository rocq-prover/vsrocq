import { expect } from "expect";
import * as vscode from "vscode";
import * as common from "../suite/common";

// runTest.ts starts this suite once for each way of finding vsrocqtop that
// the extension must be able to launch: a vsrocq.path with spaces, the
// vsrocqtop on PATH when opam is not there, and, when opam is available, the
// "opam exec -- vsrocqtop" found by auto-detection or set by hand (#1436).
suite("Launches the language server", function () {
    this.timeout(60000);

    let t: common.TestContext;
    setup(() => {
        t = new common.TestContext();
    });
    teardown(() => t.dispose());

    test("Checks a document", async () => {
        await vscode.extensions.getExtension("rocq-prover.vsrocq")!.activate();

        const doc = await t.openFixture("basic.v");
        const diagnostics = await common.waitForDiagnostics(
            doc,
            common.anyDiagnostic,
            30000,
        );

        expect(diagnostics.length).toBe(1);
        expect(diagnostics[0].message).toMatch(
            /The reference zar was not found.*/,
        );
    });
});
