import {
    commands,
    env,
    ExtensionContext,
    extensions,
    languages,
    MarkdownString,
    Selection,
    StatusBarAlignment,
    StatusBarItem,
    TextEditor,
    TextEditorRevealType,
    TextEditorSelectionChangeEvent,
    Uri,
    version,
    ViewColumn,
    window,
    workspace,
    WorkspaceEdit,
} from "vscode";

import {
    LanguageClientOptions,
    RequestType,
    ServerOptions,
    TextDocumentIdentifier,
} from "vscode-languageclient/node";

import Client from "./client";
import {
    getConfigurationOption,
    updateServerOnConfigurationChange,
} from "./configuration";
import { initializeDecorations } from "./Decorations";
import {
    sendInterpretToEnd,
    sendInterpretToPoint,
    sendInterrupt,
    sendStepBackward,
    sendStepForward,
} from "./manualChecking";
import { CommandKey } from "./package-json";
import { DocumentStateViewProvider } from "./panels/DocumentStateViewProvider";
import GoalPanel from "./panels/GoalPanel";
import SearchViewProvider from "./panels/SearchViewProvider";
import {
    sendChoosePrintingOptions,
    sendResetPrintingOptions,
    sendTogglePrintingOption,
} from "./printingOptions";
import {
    DebugFlagsRequest,
    DebugFlagsResponse,
    DocumentProofsRequest,
    DocumentProofsResponse,
    ErrorAlertNotification,
    MoveCursorNotification,
    ProofViewNotification,
    ResetRocqRequest,
    ResetRocqResponse,
    RocqLogMessage,
    SearchRocqResult,
    ToggleDebugFlagRequest,
    ToggleDebugFlagResponse,
    ToggleOptionRequest,
    ToggleOptionResponse,
} from "./protocol/types";
import { QUICKFIX_COMMAND, RocqWarningQuickFix } from "./QuickFixProvider";
import VsRocqToolchainManager, {
    ToolchainError,
    ToolChainErrorCode,
} from "./utilities/toolchain";
import { checkVersion, getRocqdocUrl } from "./utilities/versioning";

let client: Client;

export function activate(context: ExtensionContext) {
    const getDocumentProofs = (uri: Uri) => {
        const textDocument = TextDocumentIdentifier.create(uri.toString());
        const params: DocumentProofsRequest = { textDocument };
        const req = new RequestType<
            DocumentProofsRequest,
            DocumentProofsResponse,
            void
        >("prover/documentProofs");
        Client.writeToVsrocqChannel("Getting proofs for: " + uri.toString());
        return client.sendRequest(req, params);
    };

    const resetRocq = (uri: Uri) => {
        const textDocument = TextDocumentIdentifier.create(uri.toString());
        const params: ResetRocqRequest = { textDocument };
        const req = new RequestType<
            ResetRocqRequest,
            ResetRocqResponse,
            void
        >("prover/resetRocq");
        Client.writeToVsrocqChannel(uri.toString());
        return client.sendRequest(req, params).then((res) => {
            GoalPanel.resetGoalPanel();
            return res;
        });
    };

    const rocqTM = new VsRocqToolchainManager();
    // Resolve only after the server is running and configuration changes are
    // forwarded. Settings updated once activate() resolves then reach the server
    // before any document is checked.
    const ready = rocqTM.intialize().then(
        () => {
            const serverOptions = rocqTM.getServerConfiguration();
            return intializeExtension(serverOptions);
        },
        (err: ToolchainError) => {
            switch (err.status) {
                case ToolChainErrorCode.notFound:
                    window
                        .showErrorMessage(
                            "No language server found",
                            { modal: true, detail: err.message },
                            {
                                title: "Install the VsRocq language server (Recommended for Rocq >= 8.18)",
                                id: 0,
                            },
                            {
                                title: "Install VsRocq Legacy (Required for Rocq <= 8.17)",
                                id: 1,
                            },
                        )
                        .then((act) => {
                            if (act?.id === 0) {
                                commands.executeCommand(
                                    "vscode.open",
                                    Uri.parse(
                                        "https://github.com/rocq-prover/vsrocq?tab=readme-ov-file#installing-the-language-server",
                                    ),
                                );
                            }
                            if (act?.id === 1) {
                                commands.executeCommand(
                                    "extension.open",
                                    "coq-community.vscoq1",
                                );
                            }
                        });
                    break;

                case ToolChainErrorCode.launchError:
                    window
                        .showErrorMessage(
                            "Could not launch language server",
                            { modal: true, detail: err.message },
                            { title: "Get Rocq", id: 0 },
                            {
                                title: "Install VsRocq Legacy (Required for Rocq <= 8.17)",
                                id: 1,
                            },
                        )
                        .then((act) => {
                            if (act?.id === 0) {
                                commands.executeCommand(
                                    "vscode.open",
                                    Uri.parse(
                                        "https://rocq-prover.org/install",
                                    ),
                                );
                            }
                            if (act?.id === 1) {
                                commands.executeCommand(
                                    "extension.open",
                                    "coq-community.vscoq1",
                                );
                            }
                        });
            }
        },
    );

    // These work before and without a language server, so a user whose
    // setup is broken can still reach the guide and the setup report.
    registerVsrocqCommand("walkthrough", () => {
        commands.executeCommand(
            "workbench.action.openWalkthrough",
            "rocq-prover.vsrocq#rocq.welcome",
            false,
        );
    });
    registerVsrocqCommand("showLog", () => {
        Client.showLog();
    });
    registerVsrocqCommand("showSetup", () => {
        const configString = getConfigString(
            client?.initializeResult?.serverInfo,
        );
        window
            .showInformationMessage(
                configString,
                { modal: true },
                { title: "Copy to clipboard", id: 0 },
            )
            .then((act) => {
                if (act?.id === 0) {
                    env.clipboard.writeText(configString);
                }
            });
    });

    // Detect if vsrocq1 is installed and active
    const vsrocq1 = extensions.getExtension("coq-community.vscoq1");
    if (vsrocq1) {
        if (vsrocq1.isActive) {
            const message =
                "VsRocq2 is incompatible with VsRocq1. it is recommended that you disable one of them.";
            window
                .showErrorMessage(
                    message,
                    { title: "Disable VsRocq1", id: 0 },
                    { title: "Disable VsRocq2", id: 1 },
                )
                .then((act) => {
                    if (act?.id === 0) {
                        commands.executeCommand(
                            "extension.open",
                            "coq-community.vscoq1",
                        );
                    }
                    if (act?.id === 1) {
                        commands.executeCommand(
                            "extension.open",
                            "rocq-prover.vsrocq",
                        );
                    }
                });
        }
    }

    const getConfigString = (serverInfo: any) => {
        const clean_strings = (str: string | undefined) => {
            // Properly escape backticks and pipes in the string, replace newlines with spaces
            return (str ?? "not available")
                .replace(/`/g, "\\`")
                .replace(/\|/g, "\\|")
                .replace(/\n/g, " ");
        };
        return `| Debug Information | Value |
| ----------------- | -------------------------------- |
| Rocq Installation | ${clean_strings(rocqTM.getversionFullOutput())} |
| Rocq Path         | \`${clean_strings(rocqTM.getRocqPath())}\` |
| VsRocq Extension Version   | ${clean_strings(extensions.getExtension("rocq-prover.vsrocq")?.packageJSON.version)} |
| VsRocqTop Version | ${clean_strings(serverInfo?.version)} |
| VsRocqTop Path  | \`${clean_strings(rocqTM.getVsRocqTopPath())}\` |
| OS               | ${process.arch} ${process.platform} |
| VSCode Version | ${version} |
`;
    };

    function registerVsrocqTextCommand<C extends string>(
        command: `extension.rocq.${C}` extends CommandKey ? C : never,
        callback: (textEditor: TextEditor, ...args: any[]) => void,
    ) {
        context.subscriptions.push(
            commands.registerTextEditorCommand(
                "extension.rocq." + command,
                callback,
            ),
        );
    }

    function registerVsrocqCommand<C extends string>(
        command: `extension.rocq.${C}` extends CommandKey ? C : never,
        callback: (...args: any[]) => unknown,
    ) {
        context.subscriptions.push(
            commands.registerCommand("extension.rocq." + command, callback),
        );
    }

    function intializeExtension(serverOptions: ServerOptions) {
        const config = getConfigurationOption();

        let clientOptions: LanguageClientOptions = {
            documentSelector: [{ scheme: "file", language: "rocq" }],
            initializationOptions: config,
        };

        // Create the language client and start the client.
        client = new Client(serverOptions, clientOptions);

        //register the search view provider
        const searchProvider = new SearchViewProvider(
            context.extensionUri,
            client,
        );
        context.subscriptions.push(
            window.registerWebviewViewProvider(
                SearchViewProvider.viewType,
                searchProvider,
            ),
        );

        const documentStateProvider = new DocumentStateViewProvider(client);
        context.subscriptions.push(
            workspace.registerTextDocumentContentProvider(
                "vsrocq-document-state",
                documentStateProvider,
            ),
        );

        //status bar item for showing rocq version and language server version
        const statusBar: StatusBarItem = window.createStatusBarItem(
            StatusBarAlignment.Right,
            1000,
        );
        context.subscriptions.push(statusBar);

        //either the user selection or if no selection the word under the cursor,
        //null for multiline selections
        const queryTextAtCursor = (editor: TextEditor) => {
            const selection = editor.selection;
            const { end, start } = selection;
            if (end.line !== start.line) {
                return null;
            }
            const wordAtCurorRange =
                end.character !== start.character
                    ? selection
                    : editor.document.getWordRangeAtPosition(end);
            return wordAtCurorRange
                ? editor.document.getText(wordAtCurorRange)
                : undefined;
        };

        const launchQuery = (editor: TextEditor, type: string) => {
            const value = queryTextAtCursor(editor);
            if (value === null) {
                return;
            } //don't allow for multiline selections
            //focus on the query panel
            commands.executeCommand("vsrocq.search.focus");
            //open a prompt with the given word as default
            window
                .showInputBox({
                    prompt: type.charAt(0).toUpperCase() + type.slice(1),
                    value: value,
                })
                .then((queryText) => {
                    //launch the query
                    if (queryText) {
                        searchProvider.launchQuery(queryText, type);
                    }
                });
        };

        registerVsrocqTextCommand("reset", (editor) => {
            resetRocq(editor.document.uri).catch((err) => {
                window.showErrorMessage(err);
            });
        });
        registerVsrocqTextCommand("query.search", (editor) =>
            launchQuery(editor, "search"),
        );
        registerVsrocqTextCommand("query.about", (editor) =>
            launchQuery(editor, "about"),
        );
        registerVsrocqTextCommand("query.check", (editor) =>
            launchQuery(editor, "check"),
        );
        registerVsrocqTextCommand("query.locate", (editor) =>
            launchQuery(editor, "locate"),
        );
        //opens a print query in the query panel, where the form of Print is
        //chosen, without running it
        registerVsrocqTextCommand("query.print", (editor) => {
            const pattern = queryTextAtCursor(editor) ?? "";
            //once the panel has the focus, for its query field to get it
            commands
                .executeCommand("vsrocq.search.focus")
                .then(() =>
                    searchProvider.launchQuery(pattern, "print", false),
                );
        });
        registerVsrocqTextCommand("addQueryTab", () => searchProvider.addTab());
        registerVsrocqTextCommand("collapseAllQueries", () =>
            searchProvider.collapseAll(),
        );
        registerVsrocqTextCommand("expandAllQueries", () =>
            searchProvider.expandAll(),
        );
        registerVsrocqTextCommand("interrupt", (editor) =>
            sendInterrupt(editor, client),
        );
        registerVsrocqTextCommand("interpretToPoint", (editor) =>
            sendInterpretToPoint(editor, client),
        );
        registerVsrocqTextCommand("interpretToEnd", (editor) =>
            sendInterpretToEnd(editor, client),
        );
        registerVsrocqTextCommand("stepForward", (editor) =>
            sendStepForward(editor, client),
        );
        registerVsrocqTextCommand("stepBackward", (editor) =>
            sendStepBackward(editor, client),
        );
        registerVsrocqTextCommand("printing.choose", (editor) =>
            sendChoosePrintingOptions(editor, client, rocqTM.getRocqVersion()),
        );
        registerVsrocqTextCommand("printing.toggle", (editor, _edit, name) =>
            sendTogglePrintingOption(editor, client, name),
        );
        registerVsrocqTextCommand("printing.reset", (editor) =>
            sendResetPrintingOptions(editor, client),
        );
        registerVsrocqTextCommand("documentState", async (editor) => {
            documentStateProvider.setDocumentUri(editor.document.uri);

            const document = await workspace.openTextDocument(
                documentStateProvider.uri,
            );

            documentStateProvider.fire();

            await window.showTextDocument(document, {
                viewColumn: ViewColumn.Two,
                preserveFocus: true,
            });
        });

        // Toggling a flag overrides it, for the sentences executed afterwards
        // in all the documents, whatever they set; toggling it again removes
        // the override.
        const reportToggle = (what: string, override: boolean | null) => {
            const message =
                override === null
                    ? `${what} follows the documents again`
                    : `${what} is now ${override ? "on" : "off"} (overridden)`;
            Client.writeToVsrocqChannel(message);
            window.showInformationMessage(message);
        };
        const reportToggleError = (what: string) => (err: any) => {
            window.showErrorMessage(
                `Could not toggle ${what}: ${err?.message ?? err}`,
            );
        };
        const toggleOption = (option: string) => {
            const req = new RequestType<
                ToggleOptionRequest,
                ToggleOptionResponse,
                void
            >("prover/toggleOption");
            client
                .sendRequest(req, { option })
                .then(
                    (res) => reportToggle(option, res.override),
                    reportToggleError(option),
                );
        };
        registerVsrocqCommand("toggle.ltacBacktrace", () =>
            toggleOption("Ltac Backtrace"),
        );
        registerVsrocqCommand("toggle.mangleNames", () =>
            toggleOption("Mangle Names"),
        );
        registerVsrocqCommand("toggle.searchOutputNameOnly", () =>
            toggleOption("Search Output Name Only"),
        );
        registerVsrocqCommand("toggle.suggestProofUsing", () =>
            toggleOption("Suggest Proof Using"),
        );
        registerVsrocqCommand("toggle.typeclassesDebug", () =>
            toggleOption("Typeclasses Debug"),
        );
        registerVsrocqCommand("toggle.debug", async () => {
            const flagsReq = new RequestType<
                DebugFlagsRequest,
                DebugFlagsResponse,
                void
            >("prover/debugFlags");
            let flags;
            try {
                flags = (await client.sendRequest(flagsReq, {})).flags;
            } catch (err) {
                reportToggleError("Debug")(err);
                return;
            }
            const pick = await window.showQuickPick(
                flags.map((flag) => ({
                    label: flag.name,
                    description:
                        (flag.enabled ? "on" : "off") +
                        (flag.overridden ? " (overridden)" : ""),
                })),
                {
                    placeHolder: "Debug flag to toggle",
                    matchOnDescription: true,
                },
            );
            if (!pick) {
                return;
            }
            const what = `Debug "${pick.label}"`;
            const req = new RequestType<
                ToggleDebugFlagRequest,
                ToggleDebugFlagResponse,
                void
            >("prover/toggleDebugFlag");
            client
                .sendRequest(req, { name: pick.label })
                .then(
                    (res) => reportToggle(what, res.override),
                    reportToggleError(what),
                );
        });
        registerVsrocqTextCommand("showManual", () => {
            const url = getRocqdocUrl(rocqTM.getRocqVersion());
            commands.executeCommand("simpleBrowser.show", url);
        });
        registerVsrocqTextCommand("displayProofView", () => {
            const editor = window.activeTextEditor
                ? window.activeTextEditor
                : window.visibleTextEditors[0];
            GoalPanel.displayProofView(context.extensionUri, editor);
        });

        client.onNotification("prover/updateHighlights", (notification) => {
            client.saveHighlights(
                notification.uri,
                notification.preparedRange,
                notification.processingRange,
                notification.processedRange,
            );

            client.updateHightlights();
        });

        client.onNotification(
            "prover/moveCursor",
            (notification: MoveCursorNotification) => {
                const { uri, range } = notification;
                const editors = window.visibleTextEditors.filter((editor) => {
                    return editor.document.uri.toString() === uri.toString();
                });
                if (
                    getConfigurationOption("proof", "cursor", "sticky") ===
                        true ||
                    getConfigurationOption("proof", "mode") === 1
                ) {
                    editors.map((editor) => {
                        editor.selections = [
                            new Selection(range.end, range.end),
                        ];
                        editor.revealRange(range, TextEditorRevealType.Default);
                    });
                }
            },
        );

        client.onNotification(
            "prover/searchResult",
            (searchResult: SearchRocqResult) => {
                searchProvider.renderSearchResult(searchResult);
            },
        );

        client.onNotification(
            "prover/proofView",
            (proofView: ProofViewNotification) => {
                const editor = window.activeTextEditor
                    ? window.activeTextEditor
                    : window.visibleTextEditors[0];
                const autoDisplay = getConfigurationOption("goals", "auto");
                GoalPanel.proofViewNotification(
                    context.extensionUri,
                    editor,
                    proofView,
                    autoDisplay,
                );
            },
        );

        client.onNotification(
            "prover/blockOnError",
            (notification: ErrorAlertNotification) => {
                const { uri, range } = notification;
                client.createErrorAnimation(uri.toString(), [range]);
            },
        );

        client.onNotification(
            "prover/debugMessage",
            (rocqMessage: RocqLogMessage) => {
                const { message } = rocqMessage;
                const messageString = `${message}`;
                Client.writeRocqMessageLog(messageString);
            },
        );

        context.subscriptions.push(
            commands.registerCommand(QUICKFIX_COMMAND, (data) => {
                const { text, range, document } = data;
                const edit = new WorkspaceEdit();
                edit.replace(document.uri, range, text);
                workspace.applyEdit(edit);
            }),
        );
        languages.registerCodeActionsProvider(
            "rocq",
            new RocqWarningQuickFix(),
            {
                providedCodeActionKinds:
                    RocqWarningQuickFix.providedCodeActionKinds,
            },
        );

        const started = client.start().then(() => {
            checkVersion(client, context);
            const serverInfo = client.initializeResult!.serverInfo;
            const configString = new MarkdownString(
                `**Rocq Installation**

${rocqTM.getversionFullOutput()}

Path: \`${rocqTM.getRocqPath()}\`
---

**vsrocqtop** ${serverInfo?.version}

Path: \`${rocqTM.getVsRocqTopPath()}\`
`,
            );
            statusBar.text = `${serverInfo?.name} ${serverInfo?.version}, rocq ${rocqTM.getRocqVersion()}`;
            statusBar.tooltip = configString;
            statusBar.show();

            initializeDecorations(context);

            // I think vscode should handle this automatically, TODO: try again after implemeting client capabilities
            context.subscriptions.push(
                workspace.onDidChangeConfiguration((event) => {
                    updateServerOnConfigurationChange(event, client);

                    if (event.affectsConfiguration("vsrocq.proof.mode")) {
                        client.resetHighlights();
                        client.updateHightlights();
                    }

                    GoalPanel.configurationChanged();
                }),
            );

            let goalsHook = window.onDidChangeTextEditorSelection(
                (evt: TextEditorSelectionChangeEvent) => {
                    if (
                        evt.textEditor.document.languageId === "rocq" &&
                        getConfigurationOption("proof", "mode") === 1
                    ) {
                        sendInterpretToPoint(evt.textEditor, client);
                    }
                },
            );

            window.onDidChangeActiveTextEditor((editor) => {
                client.updateHightlights();
            });
        });

        context.subscriptions.push(client);
        return started;
    }

    const externalApi = {
        getDocumentProofs,
        resetRocq,
        onProofStateChanged: GoalPanel.onProofStateChanged,
    };

    return ready.then(() => externalApi);
}

// This method is called when your extension is deactivated
export function deactivate() {}
