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
open Base
open Dm
open Common
open Types

[@@@warning "-27"]

(* ********************************************************** *)

let %test_unit "schedule: parse error in proof step becomes skipped" =
  let st = dm_init_and_parse_test_doc () ~text:"Lemma a : True. Proof. idtac (fun x -> x). Qed." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(E(P O)))) in
  let init, (o, (p1,()), t) = task st s4.id (Proof(S O)) in
  [%test_eq: sentence_id option] (Some s1.id) init;
  [%test_eq: sentence_id] o s1.id;
  [%test_eq: sentence_id] t s4.id;
  [%test_eq: sentence_id] p1 s2.id;
  ()


let %test_unit "schedule: no section no proof using" =
  let st = dm_init_and_parse_test_doc ()~text:"Lemma a : True. Proof. idtac. Qed." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  let init, (o, (p1,(p2,())), t) = task st s4.id (Proof(S(S O))) in
  [%test_eq: sentence_id option] (Some s1.id) init;
  [%test_eq: sentence_id] o s1.id;
  [%test_eq: sentence_id] t s4.id;
  [%test_eq: sentence_id] p1 s2.id;
  [%test_eq: sentence_id] p2 s3.id;
  ()

let %test_unit "schedule: transparent lemma" =
  let st = dm_init_and_parse_test_doc ()~text:"Lemma a : True. Proof. idtac. Defined." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  let init, e = task st s4.id Exec in
  [%test_eq: sentence_id option] (Some s3.id) init;
  [%test_eq: sentence_id] e s4.id;
  ()

(* Rocq 8.x names the library Coq and uses the Derive ... SuchThat ... As syntax. *)
[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20"]
let derive_text = "From Coq Require Import Derive. Derive x SuchThat (x = 1) As a. Proof. subst x; reflexivity. Qed."
[%%else]
let derive_text = "From Corelib Require Import Derive. Derive x in (x = 1) as a. Proof. subst x; reflexivity. Qed."
[%%endif]

let %test_unit "schedule: opener without opacity guarantee" =
  let st = dm_init_and_parse_test_doc ()~text:derive_text in
  let st, (s1, (s2, (s3, (s4, (s5, ()))))) = dm_parse st (P(P(P(P(P O))))) in
  let init, e = task st s5.id Exec in
  [%test_eq: sentence_id option] (Some s4.id) init;
  [%test_eq: sentence_id] e s5.id;
  ()

let %test_unit "schedule: section with proof using" =
  let st = dm_init_and_parse_test_doc ()~text:"Section A. Variable x : Prop. Lemma a : True. Proof. idtac. Qed." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, ())))))) = dm_parse st (P(P(P(P(P(P O)))))) in
  let init, q = task st s6.id Exec in
  [%test_eq: sentence_id option] (Some s5.id) init;
  [%test_eq: sentence_id] q s6.id;
  ()

let %test_unit "schedule: section closed" =
  let st = dm_init_and_parse_test_doc ()~text:"Section A. End A. Lemma a : True. Proof. idtac. Qed." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, ())))))) = dm_parse st (P(P(P(P(P(P O)))))) in
  let init, (o, (p1,(p2,())), t) = task st s6.id (Proof(S(S O))) in
  [%test_eq: sentence_id option] (Some s3.id) init;
  [%test_eq: sentence_id] o s3.id;
  [%test_eq: sentence_id] t s6.id;
  [%test_eq: sentence_id] p1 s4.id;
  [%test_eq: sentence_id] p2 s5.id;
  ()

let %test_unit "schedule: empty proof" =
  let st = dm_init_and_parse_test_doc ()~text:"Lemma a : True. Qed." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let init, (o, (), t) = task st s2.id (Proof O) in
  [%test_eq: sentence_id option] (Some s1.id) init;
  [%test_eq: sentence_id] o s1.id;
  [%test_eq: sentence_id] t s2.id;
  ()

let %test_unit "schedule: restart" =
  let st = dm_init_and_parse_test_doc ()~text:"Lemma a : True. Proof. idtac. Restart. Restart. exact I. Qed. Check a." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, (s7, (s8, ())))))))) = dm_parse st (P(P(P(P(P(P(P(P O)))))))) in
  let init, (r, opener) = task st s4.id RestartCurrentProof in
  [%test_eq: sentence_id option] (Some s3.id) init;
  [%test_eq: sentence_id] r s4.id;
  [%test_eq: sentence_id] opener s1.id;
  let init, (_, opener) = task st s5.id RestartCurrentProof in
  [%test_eq: sentence_id option] (Some s4.id) init;
  [%test_eq: sentence_id] opener s1.id;
  (* not delegated *)
  let init, _ = task st s7.id Exec in
  [%test_eq: sentence_id option] (Some s6.id) init

let %test_unit "schedule: restart outside a proof" =
  let st = dm_init_and_parse_test_doc ()~text:"Restart." in
  let st, (s1, ()) = dm_parse st (P O) in
  ignore (task st s1.id Skip)

let %test_unit "schedule: restart after side effect" =
  let st = dm_init_and_parse_test_doc ()~text:"Lemma a : True. Definition f := 0. Restart. exact I. Qed." in
  let st, (s1, (s2, (s3, (s4, (s5, ()))))) = dm_parse st (P(P(P(P(P O))))) in
  ignore (task st s3.id Skip)

let %test_unit "schedule: restart with control" =
  let st = dm_init_and_parse_test_doc ()~text:"Lemma a : True. Time Restart. exact I. Qed." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  ignore (task st s2.id Skip)
