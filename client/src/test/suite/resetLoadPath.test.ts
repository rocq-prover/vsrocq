import { expect } from "expect";
import { execFile } from "node:child_process";
import * as fs from "node:fs/promises";
import * as path from "node:path";
import { promisify } from "node:util";
import * as vscode from "vscode";
import { getConfigurationOption } from "../../configuration";
import { parseRocqVersion } from "../../utilities/toolchain";
import * as common from "./common";

const exec = promisify(execFile);

suite("Reset load path", function () {
    this.timeout(30000);

    for (const [title, editProjectFile] of [
        ["Reset finds a library built in a new load-path subdirectory", false],
        [
            "Reset still finds the library if the project file became incomplete",
            true,
        ],
    ] as const) {
        test(title, async function () {
            const server = getConfigurationOption("path");
            const { stdout } = await exec(server, ["-v"]);
            const version = parseRocqVersion(stdout);
            if (!version)
                throw new Error(`Cannot determine Rocq version for ${server}`);
            // Coq 8.x discovers load paths at server startup, not per document.
            if (version.startsWith("8.")) this.skip();

            // Prefer the selected server's toolchain (e.g. an opam switch).
            let compiler: string | undefined;
            for (const candidate of [
                path.join(path.dirname(server), "rocq"),
                "rocq",
            ]) {
                try {
                    const { stdout } = await exec(candidate, ["--version"]);
                    if (parseRocqVersion(stdout) === version) {
                        compiler = candidate;
                        break;
                    }
                } catch (error) {
                    if ((error as NodeJS.ErrnoException).code !== "ENOENT")
                        throw error;
                }
            }
            if (!compiler) {
                throw new Error(
                    `No Rocq ${version} compiler found for ${server}`,
                );
            }

            const t = new common.TestContext();
            const workspace = vscode.workspace.workspaceFolders![0].uri.fsPath;
            const project = await fs.mkdtemp(
                path.join(workspace, "reset-load-path-"),
            );
            try {
                const loadPath = path.join(project, "_build");
                const dep = path.join(loadPath, "Dep");
                const source = path.join(project, "B.v");
                const uri = vscode.Uri.file(source);
                const projectFile = path.join(project, "_CoqProject");
                await fs.mkdir(loadPath);
                await fs.writeFile(projectFile, "-Q _build Refresh\n");
                await fs.writeFile(
                    source,
                    "From Refresh.Dep Require Import A.\n" +
                        "Definition pinned : marker = 0 := eq_refl.\n" +
                        "Check pinned.\n",
                );

                await vscode.extensions
                    .getExtension("rocq-prover.vsrocq")!
                    .activate();
                await t.configure(["proof", "mode"], 1);
                await t.configure(["proof", "block"], true);
                await t.configure(["diagnostics", "full"], true);
                await vscode.window.showTextDocument(uri, { preview: false });
                const before = await common.waitForDiagnostics(
                    uri,
                    common.diagnosticOnLine(0),
                );
                expect(before.map((d) => d.message).join("\n")).toContain(
                    "Cannot find a physical path bound to logical path",
                );

                // As with a Dune build, the qualified subdirectory first appears
                // after opening the consumer. Compile directly to avoid a Dune
                // version requirement in the extension tests.
                await fs.mkdir(dep);
                const dependency = path.join(dep, "A.v");
                await fs.writeFile(
                    dependency,
                    "Definition marker : nat := 0.\n",
                );
                await exec(compiler, [
                    "compile",
                    "-q",
                    "-Q",
                    loadPath,
                    "Refresh",
                    dependency,
                ]);
                await fs.access(path.join(dep, "A.vo"));
                if (editProjectFile) {
                    // Re-parsing this incomplete option would exit the server.
                    await fs.writeFile(projectFile, '-arg "-I"\n');
                }

                await vscode.commands.executeCommand("extension.rocq.reset");
                // Check's output proves the document actually ran to the end,
                // unlike the empty diagnostics also published when Reset starts.
                const checked = await common.waitForDiagnostics(uri, (ds) =>
                    ds.some(
                        (d) =>
                            d.range.start.line === 2 &&
                            d.message.includes("pinned"),
                    ),
                );
                expect(
                    checked.filter(
                        (d) => d.severity === vscode.DiagnosticSeverity.Error,
                    ),
                ).toEqual([]);
            } finally {
                await t.dispose();
                await fs.rm(project, { recursive: true, force: true });
            }
        });
    }
});
