import { expect } from "expect";
import * as fs from "node:fs/promises";
import * as vscode from "vscode";
import * as common from "./common";

suite("Diagnostics for deleted files", function () {
    this.timeout(30000);

    let t: common.TestContext;
    setup(async () => {
        t = new common.TestContext();
        await vscode.extensions.getExtension("rocq-prover.vsrocq")!.activate();
        await t.configure(["proof", "mode"], 1);
    });
    teardown(() => t.dispose());

    async function openFilesWithDiagnostics() {
        const target = await t.openFixture("basic.v");
        const control = await t.openFixture("warn.v");
        const [, controlDiagnostics] = await Promise.all([
            common.waitForDiagnostics(target, common.anyDiagnostic),
            common.waitForDiagnostics(control, common.anyDiagnostic),
        ]);
        return { target, control, controlDiagnostics };
    }

    test("clears diagnostics after an external deletion and accepts a recreated file", async () => {
        const { target, control, controlDiagnostics } =
            await openFilesWithDiagnostics();
        const content = await fs.readFile(target.fsPath);
        // Closed files can still have diagnostics; the filesystem event must
        // clear these too, even though there is no editor left to notify us.
        await vscode.commands.executeCommand(
            "workbench.action.closeAllEditors",
        );
        expect(vscode.languages.getDiagnostics(target).length).toBeGreaterThan(
            0,
        );

        await fs.unlink(target.fsPath);
        await common.waitForDiagnostics(target, (d) => d.length === 0);
        expect(vscode.languages.getDiagnostics(control)).toEqual(
            controlDiagnostics,
        );

        await fs.writeFile(target.fsPath, content);
        const doc = await vscode.workspace.openTextDocument(target);
        const editor = await vscode.window.showTextDocument(doc, {
            preview: false,
        });
        // Make a new error: some servers do not republish on reopen alone.
        expect(
            await editor.edit((edit) => {
                edit.insert(
                    new vscode.Position(0, 0),
                    "Check recreated_missing_reference.\n",
                );
            }),
        ).toBe(true);
        expect(await doc.save()).toBe(true);
        const diagnostics = await common.waitForDiagnostics(
            target,
            common.diagnosticOnLine(0),
        );
        const newError = diagnostics.find((d) => d.range.start.line === 0);
        expect(newError?.message).toContain("recreated_missing_reference");
    });

    test("clears only the old URI when a file is renamed through VS Code", async () => {
        const { target, control, controlDiagnostics } =
            await openFilesWithDiagnostics();
        const destination = target.with({
            path: target.path.replace(/\.v$/, "_renamed.v"),
        });
        t.trackFile(destination);
        const edit = new vscode.WorkspaceEdit();
        edit.renameFile(target, destination);
        expect(await vscode.workspace.applyEdit(edit)).toBe(true);

        await common.waitForDiagnostics(target, (d) => d.length === 0);
        expect(vscode.languages.getDiagnostics(control)).toEqual(
            controlDiagnostics,
        );

        const doc = await vscode.workspace.openTextDocument(destination);
        await vscode.window.showTextDocument(doc, { preview: false });
        await common.waitForDiagnostics(destination, common.anyDiagnostic);
    });
});
