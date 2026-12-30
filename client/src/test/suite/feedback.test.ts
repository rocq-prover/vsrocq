import { expect } from "expect";
// You can import and use all API from the 'vscode' module
// as well as import your extension to test it
import * as vscode from "vscode";
import * as common from "./common";

suite("Should get diagnostics in the appropriate tab", function () {
    this.timeout(20000);

    let t: common.TestContext;
    setup(() => {
        t = new common.TestContext();
    });
    teardown(() => t.dispose());

    test("Checking proofs in master", async () => {
        const ext = vscode.extensions.getExtension("rocq-prover.vsrocq")!;
        await ext.activate();

        await t.configure(["proof", "mode"], 1);

        const doc1 = await t.openFixture("basic.v");
        const doc2 = await t.openFixture("warn.v");

        const [diagnostics1, diagnostics2] = await Promise.all([
            common.waitForDiagnostics(doc1, common.anyDiagnostic),
            common.waitForDiagnostics(doc2, common.anyDiagnostic),
        ]);

        expect(diagnostics1.length).toBe(1);
        expect(diagnostics1[0].message).toMatch(
            /The reference zar was not found.*/,
        );
        expect(diagnostics1[0].severity).toBe(vscode.DiagnosticSeverity.Error);

        expect(diagnostics2.length).toBe(1);
        expect(diagnostics2[0].message).toMatch(
            /.*There is no flag or option.*/,
        );
        expect(diagnostics2[0].severity).toBe(
            vscode.DiagnosticSeverity.Warning,
        );
    });

    test("Hiding info messages by default", async () => {
        const ext = vscode.extensions.getExtension("rocq-prover.vsrocq")!;
        await ext.activate();

        await t.configure(["proof", "mode"], 1);

        // Wait for the error on the last line, so that `Check` has already run.
        // The result contains the diagnostics of the whole file.
        const doc = await t.openFixture("check.v");
        const diagnostics = await common.waitForDiagnostics(
            doc,
            common.diagnosticOnLine(2),
        );

        expect(diagnostics.map((d) => d.severity)).toEqual([
            vscode.DiagnosticSeverity.Error,
        ]);
    });
});
