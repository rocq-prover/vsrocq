import * as fs from "node:fs/promises";
import * as path from "path";
import * as tmp from "tmp-promise";

import { runTests } from "@vscode/test-electron";

async function runSuite(
    suite: string,
    vsrocqPath: string,
    extensionTestsEnv?: { [key: string]: string },
) {
    // The folder containing the Extension Manifest package.json
    // Passed to `--extensionDevelopmentPath`
    const extensionDevelopmentPath = path.resolve(__dirname, "../../");

    // The path to test runner
    // Passed to --extensionTestsPath
    const extensionTestsPath = path.resolve(__dirname, suite);

    const storagePath = await tmp.dir();
    const userDataDir = path.join(storagePath.path, "settings");
    const userSettingsPath = path.join(userDataDir, "User");

    const vsrocqArgs = process.env.VSROCQARGS?.split(" ");

    const userSettings = {
        "vsrocq.path": vsrocqPath,
        "vsrocq.args": vsrocqArgs,
        "vsrocq.proof.mode": 1,
        "vsrocq.proof.block": false,
    };

    await fs.mkdir(userSettingsPath, { recursive: true });
    await fs.writeFile(
        path.join(userSettingsPath, "settings.json"),
        JSON.stringify(userSettings),
        "utf-8",
    );

    const launchArgs = [
        path.resolve(__dirname, "../../testFixture"),
        "--disable-extensions",
        "--user-data-dir=" + userDataDir,
    ];

    await runTests({
        extensionDevelopmentPath,
        extensionTestsPath,
        launchArgs,
        extensionTestsEnv,
    });
}

async function writeScript(dir: string, name: string, body: string) {
    const script = path.join(dir, name);
    await fs.writeFile(script, `#!/bin/sh\n${body}\n`, { mode: 0o755 });
    return script;
}

// A vsrocqtop whose path contains a space: a wrapper script, in a directory
// with a space in its name, that runs the real one.
async function vsrocqtopInDirWithSpace(vsrocqPath: string) {
    const dir = path.join((await tmp.dir()).path, "with space");
    await fs.mkdir(dir);
    return writeScript(dir, "vsrocqtop", `exec "${vsrocqPath}" "$@"`);
}

// A PATH on which vsrocqtop is found but opam fails, as if it was not
// installed, so that auto-detection must fall back to looking up vsrocqtop.
async function pathWithoutOpam(vsrocqPath: string) {
    const dir = (await tmp.dir()).path;
    await writeScript(dir, "vsrocqtop", `exec "${vsrocqPath}" "$@"`);
    await writeScript(dir, "opam", "exit 127");
    return `${dir}${path.delimiter}${process.env.PATH}`;
}

async function main() {
    try {
        const vsrocqPath =
            process.env.VSROCQPATH ||
            path.resolve(
                __dirname,
                "../../../language-server/_build/install/default/bin/vsrocqtop",
            );
        await runSuite("./suite/index", vsrocqPath);

        // A vsrocq.path that does not exist, so the extension activates
        // without a language server.
        const missing = path.join((await tmp.dir()).path, "vsrocqtop");
        await runSuite("./noserver/index", missing);

        if (process.platform !== "win32") {
            await runSuite(
                "./launch/index",
                await vsrocqtopInDirWithSpace(vsrocqPath),
            );
            await runSuite("./launch/index", "", {
                PATH: await pathWithoutOpam(vsrocqPath),
            });
        }

        // Set by the CI jobs that install vsrocqtop with opam. An empty
        // vsrocq.path makes the extension look for it with opam (#1436).
        if (process.env.VSROCQ_TEST_OPAM) {
            await runSuite("./launch/index", "");
            await runSuite("./launch/index", "opam exec -- vsrocqtop");
        }
    } catch (err) {
        console.error("Failed to run tests");
        process.exit(1);
    }
}

main();
