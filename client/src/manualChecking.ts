import { TextEditor } from "vscode";
import { LSPErrorCodes } from "vscode-languageclient";

import Client from "./client";
import { makeVersionedDocumentId } from "./utilities/utils";

const sendRequest = async (client: Client, method: string, params: object) => {
    try {
        await client.sendRequest(method, params);
    } catch (err: any) {
        // The user interrupted the request.
        if (err?.code === LSPErrorCodes.RequestCancelled) {
            return;
        }
        Client.writeToVsrocqChannel(
            `[${method}] ${err?.message ?? String(err)}`,
        );
    }
};

export const sendInterrupt = (editor: TextEditor, client: Client) => {
    const textDocument = makeVersionedDocumentId(editor);
    sendRequest(client, "prover/interrupt", { textDocument });
};

export const sendInterpretToPoint = (editor: TextEditor, client: Client) => {
    const textDocument = makeVersionedDocumentId(editor);
    const position = editor.selection.active;
    sendRequest(client, "prover/interpretToPoint", {
        textDocument: textDocument,
        position: position,
    });
};

export const sendInterpretToEnd = (editor: TextEditor, client: Client) => {
    const textDocument = makeVersionedDocumentId(editor);
    sendRequest(client, "prover/interpretToEnd", {
        textDocument: textDocument,
    });
};

export const sendStepForward = (editor: TextEditor, client: Client) => {
    const textDocument = makeVersionedDocumentId(editor);
    sendRequest(client, "prover/stepForward", {
        textDocument: textDocument,
    });
};

export const sendStepBackward = (editor: TextEditor, client: Client) => {
    const textDocument = makeVersionedDocumentId(editor);
    sendRequest(client, "prover/stepBackward", {
        textDocument: textDocument,
    });
};
