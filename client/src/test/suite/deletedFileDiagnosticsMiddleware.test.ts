import { expect } from "expect";
import * as vscode from "vscode";
import { createDeletedFileDiagnostics } from "../../deletedFileDiagnostics";

suite("Deleted file diagnostics middleware", () => {
    const target = vscode.Uri.file("/fixtures/deleted.v");
    const control = vscode.Uri.file("/fixtures/untouched.v");
    const diagnostics = [
        new vscode.Diagnostic(new vscode.Range(0, 0, 0, 1), "Test error"),
    ];

    test("blocks late publishes for the old URI until the file is recreated", () => {
        const cleared: vscode.Uri[] = [];
        const published: vscode.Uri[] = [];
        const { middleware, didDelete, didCreate } =
            createDeletedFileDiagnostics(
                (uri) => cleared.push(uri),
                () => false,
            );
        const publish = (uri: vscode.Uri) =>
            middleware.handleDiagnostics(uri, diagnostics, (uri) => {
                published.push(uri);
            });

        publish(target);
        didDelete(target);
        publish(target);
        publish(control);
        expect(cleared).toEqual([target]);
        expect(published).toEqual([target, control]);

        didCreate(target);
        publish(target);
        expect(published).toEqual([target, control, target]);
    });

    test("can restore delivery before the create event, but only if the file exists", () => {
        let fileExists = false;
        const published: vscode.Uri[] = [];
        const { middleware, didDelete } = createDeletedFileDiagnostics(
            () => {},
            () => fileExists,
        );
        const publish = () =>
            middleware.handleDiagnostics(target, diagnostics, (uri) => {
                published.push(uri);
            });

        didDelete(target);
        publish();
        expect(published).toEqual([]);

        fileExists = true;
        publish();
        expect(published).toEqual([target]);
    });
});
