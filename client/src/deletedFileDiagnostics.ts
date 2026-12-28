import { existsSync } from "node:fs";
import type { Uri } from "vscode";
import type { Middleware } from "vscode-languageclient/node";

export function createDeletedFileDiagnostics(
    clearDiagnostics: (uri: Uri) => void,
    fileExists = (uri: Uri) => existsSync(uri.fsPath),
) {
    const deleted = new Set<string>();

    const middleware = {
        handleDiagnostics(uri, diagnostics, next) {
            const key = uri.toString();
            if (deleted.has(key)) {
                // VS Code can reuse the editor buffer after the file is
                // recreated, without sending a new didOpen. Do not rely on a
                // create event arriving before the next diagnostics publish.
                if (!fileExists(uri)) {
                    return;
                }
                deleted.delete(key);
            }
            next(uri, diagnostics);
        },
    } satisfies Pick<Middleware, "handleDiagnostics">;

    return {
        middleware,
        didCreate(uri: Uri) {
            deleted.delete(uri.toString());
        },
        didDelete(uri: Uri) {
            if (uri.scheme === "file") {
                deleted.add(uri.toString());
                clearDiagnostics(uri);
            }
        },
    };
}
