(**************************************************************************)
(*                                                                        *)
(*                                 VSRocq                                  *)
(*                                                                        *)
(*                   Copyright INRIA and contributors                     *)
(*       (see version control and README file for authors & dates)        *)
(*                                                                        *)
(**************************************************************************)
(*                                                                        *)
(*   This file is distributed under the terms of the MIT License.         *)
(*   See LICENSE file.                                                    *)
(*                                                                        *)
(**************************************************************************)
open Lsp.Types
open LspWrapper
open Printing

open Ppx_yojson_conv_lib.Yojson_conv.Primitives

module Notification = struct

  module Client = struct

    module InterpretToPointParams = struct

      type t = {
        textDocument : VersionedTextDocumentIdentifier.t;
        position : Position.t;
      } [@@deriving yojson]

    end

    module InterpretToEndParams = struct

      type t = {
        textDocument : VersionedTextDocumentIdentifier.t;
      } [@@deriving yojson]

    end

    module StepBackwardParams = struct

      type t = {
        textDocument : VersionedTextDocumentIdentifier.t;
      } [@@deriving yojson]

    end

    module StepForwardParams = struct

      type t = {
        textDocument : VersionedTextDocumentIdentifier.t;
      } [@@deriving yojson]

    end

    module InterruptParams = struct

        type t = {
          textDocument : VersionedTextDocumentIdentifier.t;
        } [@@deriving yojson]
  
      end

    type t =
    | Std of Lsp.Client_notification.t
    | InterpretToEnd of InterpretToEndParams.t
    | InterpretToPoint of InterpretToPointParams.t
    | StepForward of StepForwardParams.t
    | StepBackward of StepBackwardParams.t
    | Interrupt of InterruptParams.t

    let of_jsonrpc (Jsonrpc.Notification.{ method_; params } as notif) =
      let open Lsp.Import.Result.O in
      match method_ with
      | "prover/interpretToPoint" ->
        let+ params = Lsp.Import.Json.message_params params InterpretToPointParams.t_of_yojson in
        InterpretToPoint params
      | "prover/stepBackward" ->
        let+ params = Lsp.Import.Json.message_params params StepBackwardParams.t_of_yojson in
        StepBackward params
      | "prover/stepForward" ->
        let+ params = Lsp.Import.Json.message_params params StepForwardParams.t_of_yojson in
        StepForward params
      | "prover/interpretToEnd" ->
        let+ params = Lsp.Import.Json.message_params params InterpretToEndParams.t_of_yojson in
        InterpretToEnd params
      | "prover/interrupt" ->
        let+ params = Lsp.Import.Json.message_params params InterruptParams.t_of_yojson in
        Interrupt params
      | _ ->
        let+ notif = Lsp.Client_notification.of_jsonrpc notif in
        Std notif 

  end

  module Server = struct

    module MoveCursorParams = struct
      
      type t = {
        uri: DocumentUri.t; 
        range: Range.t;
      } [@@deriving yojson]

    end

    module BlockOnErrorParams = struct
      
      type t = {
        uri: DocumentUri.t; 
        range: Range.t;
      } [@@deriving yojson]

    end

    module ProofViewParams = struct

      type t = {
        range: Range.t;
        proof: ProofState.t option;
        messages: (DiagnosticSeverity.t * pp) list;
        pp_proof: PpProofState.t option;
        pp_messages: (DiagnosticSeverity.t *string) list;
      } [@@deriving yojson]

    end

    module StructuredProofViewParams = struct

      type t = {
        range: Range.t;
        proof: StructuredProofState.t option;
        messages: (DiagnosticSeverity.t * pp) list;
      } [@@deriving yojson]

    end

    module RocqLogMessageParams = struct
      
      type t = {
        (* currently we don't have access to the Uri *)
        (* uri: DocumentUri.t; *)
        message: string;
      } [@@deriving yojson]

    end

    type t =
    | Std of Lsp.Server_notification.t
    | UpdateHighlights of overview
    | MoveCursor of MoveCursorParams.t
    | BlockOnError of BlockOnErrorParams.t
    | ProofView of ProofViewParams.t
    | StructuredProofView of StructuredProofViewParams.t
    | RocqLogMessage of RocqLogMessageParams.t
    | SearchResult of query_result

    let to_jsonrpc = function
      | Std notification ->
        Lsp.Server_notification.to_jsonrpc notification
      | UpdateHighlights params ->
        let method_ = "prover/updateHighlights" in
        let params = yojson_of_overview params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }
      | ProofView params -> 
        let method_ = "prover/proofView" in
        let params = ProofViewParams.yojson_of_t params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }
      | StructuredProofView params ->
        let method_ = "prover/structuredProofView" in
        let params = StructuredProofViewParams.yojson_of_t params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }
      | SearchResult params ->
        let method_ = "prover/searchResult" in
        let params = yojson_of_query_result params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }      
      | MoveCursor params ->
        let method_ = "prover/moveCursor" in 
        let params = MoveCursorParams.yojson_of_t params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }
      | BlockOnError params ->
        let method_ = "prover/blockOnError" in 
        let params = BlockOnErrorParams.yojson_of_t params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }
      | RocqLogMessage params ->
        let method_ = "prover/debugMessage" in
        let params = RocqLogMessageParams.yojson_of_t params in
        let params = Some (Jsonrpc.Structured.t_of_yojson params) in
        Jsonrpc.Notification.{ method_; params }


    end

end

module Request = struct

  module Client = struct

  module ResetParams = struct

    type t = {
      textDocument : TextDocumentIdentifier.t;
    } [@@deriving yojson]

  end

  module AboutParams = struct

    type t = {
      textDocument : VersionedTextDocumentIdentifier.t;
      position : Position.t;
      pattern : string;
    } [@@deriving yojson]

  end

  module CheckParams = struct

    type t = {
      textDocument : VersionedTextDocumentIdentifier.t;
      position : Position.t;
      pattern : string;
    } [@@deriving yojson]

  end

  module LocateParams = struct

    type t = {
      textDocument : VersionedTextDocumentIdentifier.t;
      position : Position.t;
      pattern : string;
    } [@@deriving yojson]

  end

  module PrintParams = struct

    type t = {
      textDocument : VersionedTextDocumentIdentifier.t;
      position : Position.t;
      pattern : string;
    } [@@deriving yojson]

  end

  module SearchParams = struct

    type t = {
      textDocument : VersionedTextDocumentIdentifier.t;
      position : Position.t;
      pattern : string;
      id : string;
    } [@@deriving yojson]

  end

  module DocumentStateParams = struct 

    type t = {
      textDocument : TextDocumentIdentifier.t;
    } [@@deriving yojson]

  end

  module DocumentStateResult = struct
    
    type t = {
      document : string;
    } [@@deriving yojson]

  end

  module DocumentProofsParams = struct
    
    type t = {
      textDocument: TextDocumentIdentifier.t
    } [@@deriving yojson]

  end

  module DocumentProofsResult = struct
    
    type t = {
      proofs: ProofState.proof_block list;
    } [@@deriving yojson]

  end

  module PrintingOptionsParams = struct

    type t = {
      textDocument : VersionedTextDocumentIdentifier.t;
      position : Position.t;
    } [@@deriving yojson]

  end

  module PrintingOptionsResult = struct

    type t = {
      options : PrintingOptions.printing_option list;
    } [@@deriving yojson]

  end

  module SetPrintingOptionParams = struct

    type t = {
      textDocument : TextDocumentIdentifier.t;
      name : string;
      value : bool;
    } [@@deriving yojson]

  end

  module DebugFlagsParams = struct

    (* no parameters, but JSON-RPC requests must carry some *)
    type t = unit
    let t_of_yojson (_ : Yojson.Safe.t) = ()
    let yojson_of_t () : Yojson.Safe.t = `Assoc []

  end

  module DebugFlag = struct

    type t = {
      name : string;
      enabled : bool; (* override included *)
      overridden : bool;
    } [@@deriving yojson]

  end

  module DebugFlagsResult = struct

    type t = {
      flags : DebugFlag.t list;
    } [@@deriving yojson]

  end

  module ToggleDebugFlagParams = struct

    type t = {
      name : string;
    } [@@deriving yojson]

  end

  module ToggleDebugFlagResult = struct

    type t = {
      override : bool option; (* None: the override was removed *)
    } [@@deriving yojson]

  end

  module ToggleOptionParams = struct

    type t = {
      option : string; (* e.g. "Ltac Backtrace" *)
    } [@@deriving yojson]

  end

  module ToggleOptionResult = struct

    type t = {
      override : bool option; (* None: the override was removed *)
    } [@@deriving yojson]

  end

  module ResetPrintingOptionsParams = struct

    type t = {
      textDocument : TextDocumentIdentifier.t;
    } [@@deriving yojson]

  end

  type 'a t =
  | Std : 'a Lsp.Client_request.t -> 'a t
  | Reset : ResetParams.t -> unit t
  | About : AboutParams.t -> pp t
  | Check : CheckParams.t -> pp t
  | Locate : LocateParams.t -> pp t
  | Print : PrintParams.t -> pp t
  | Search : SearchParams.t -> unit t
  | DocumentState : DocumentStateParams.t -> DocumentStateResult.t t
  | DocumentProofs : DocumentProofsParams.t -> DocumentProofsResult.t t
  | PrintingOptions : PrintingOptionsParams.t -> PrintingOptionsResult.t t
  | SetPrintingOption : SetPrintingOptionParams.t -> unit t
  | ResetPrintingOptions : ResetPrintingOptionsParams.t -> unit t
  | DebugFlags : DebugFlagsParams.t -> DebugFlagsResult.t t
  | ToggleDebugFlag : ToggleDebugFlagParams.t -> ToggleDebugFlagResult.t t
  | ToggleOption : ToggleOptionParams.t -> ToggleOptionResult.t t

  type packed = Pack : 'a t -> packed

  let t_of_jsonrpc (Jsonrpc.Request.{ method_; params } as req) =
    let open Lsp.Import.Result.O in
    match method_ with
    | "prover/resetRocq" ->
      let+ params = Lsp.Import.Json.message_params params ResetParams.t_of_yojson in
      Pack (Reset params)
    | "prover/search" ->
      let+ params = Lsp.Import.Json.message_params params SearchParams.t_of_yojson in
      Pack (Search params)
    | "prover/about" ->
      let+ params = Lsp.Import.Json.message_params params AboutParams.t_of_yojson in
      Pack (About params)
    | "prover/check" ->
      let+ params = Lsp.Import.Json.message_params params CheckParams.t_of_yojson in
      Pack (Check params)
    | "prover/locate" ->
      let+ params = Lsp.Import.Json.message_params params LocateParams.t_of_yojson in
      Pack (Locate params)
    | "prover/print" ->
      let+ params = Lsp.Import.Json.message_params params PrintParams.t_of_yojson in
      Pack (Print params)
    | "prover/documentState" ->
      let+ params = Lsp.Import.Json.message_params params DocumentStateParams.t_of_yojson in
      Pack (DocumentState params)
    | "prover/documentProofs" ->
      let+ params = Lsp.Import.Json.message_params params DocumentProofsParams.t_of_yojson in
      Pack (DocumentProofs params)
    | "prover/printingOptions" ->
      let+ params = Lsp.Import.Json.message_params params PrintingOptionsParams.t_of_yojson in
      Pack (PrintingOptions params)
    | "prover/setPrintingOption" ->
      let+ params = Lsp.Import.Json.message_params params SetPrintingOptionParams.t_of_yojson in
      Pack (SetPrintingOption params)
    | "prover/resetPrintingOptions" ->
      let+ params = Lsp.Import.Json.message_params params ResetPrintingOptionsParams.t_of_yojson in
      Pack (ResetPrintingOptions params)
    | "prover/debugFlags" ->
      let+ params = Lsp.Import.Json.message_params params DebugFlagsParams.t_of_yojson in
      Pack (DebugFlags params)
    | "prover/toggleDebugFlag" ->
      let+ params = Lsp.Import.Json.message_params params ToggleDebugFlagParams.t_of_yojson in
      Pack (ToggleDebugFlag params)
    | "prover/toggleOption" ->
      let+ params = Lsp.Import.Json.message_params params ToggleOptionParams.t_of_yojson in
      Pack (ToggleOption params)
    | _ ->
      let+ E req = Lsp.Client_request.of_jsonrpc req in
      Pack (Std req)

  let yojson_of_result : type a. a t -> a -> Yojson.Safe.t =
    fun req resp ->
      match req with
      | Reset _ -> yojson_of_unit resp
      | About _ -> yojson_of_pp resp
      | Check _ -> yojson_of_pp resp
      | Locate _ -> yojson_of_pp resp
      | Print _ -> yojson_of_pp resp
      | Search _ -> yojson_of_unit resp
      | DocumentState _ -> DocumentStateResult.(yojson_of_t resp)
      | DocumentProofs _ -> DocumentProofsResult.(yojson_of_t resp)
      | PrintingOptions _ -> PrintingOptionsResult.(yojson_of_t resp)
      | SetPrintingOption _ -> yojson_of_unit resp
      | ResetPrintingOptions _ -> yojson_of_unit resp
      | DebugFlags _ -> DebugFlagsResult.(yojson_of_t resp)
      | ToggleDebugFlag _ -> ToggleDebugFlagResult.(yojson_of_t resp)
      | ToggleOption _ -> ToggleOptionResult.(yojson_of_t resp)
      | Std req -> Lsp.Client_request.yojson_of_result req resp

  end

end
