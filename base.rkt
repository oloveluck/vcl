#lang racket/base

;;; base.rkt — the module language for #lang vcl.
;;;
;;; The file's single VCL expression is parsed and compiled to a compose WHEN THE MODULE IS BUILT, by
;;; the reader (lang/reader.rkt: an expression that does not parse, or that a compose cannot hold,
;;; is a syntax error at its character, like every other lang here), which hands over
;;; (vcl-module-form text expression compose valueset). The built module holds those as literals:
;;; loading it parses nothing, and neither the parser nor the compiler is loaded (this module
;;; requires neither, at any phase). A value set depends on its text alone, so there is nothing to
;;; rebuild for. (The family's rule for module languages is stated in fhir/lang/kept.)
;;; The module provides:
;;;   source     : the original text
;;;   expression : the VCL AST (prefab)
;;;   compose    : the ValueSet.compose jsexpr
;;;   valueset   : the full ValueSet resource jsexpr (url = the implicit VCL url)
;;; `main` prints the ValueSet JSON.

(require (for-syntax racket/base syntax/parse)
         racket/lazy-require
         (only-in fhir/lang/kept define-reader-form)
         (only-in fhir/registry register-resources!))
(lazy-require [fhir/serialize/fhir-json (write-fhir-json)])

(provide (except-out (all-from-out racket/base) #%module-begin)
         (rename-out [vcl-module-begin #%module-begin])
         vcl-module-form)

;; the reader's form means something only as a module's whole body
(define-reader-form vcl-module-form "vcl")

(define-syntax (vcl-module-begin stx)
  (syntax-parse stx
    [(_ ((~datum vcl-module-form) text:str kept-expression kept-compose kept-valueset))
     #'(#%module-begin
        (define source 'text)
        (define expression 'kept-expression)
        (define compose 'kept-compose)
        (define valueset 'kept-valueset)
        ;; the module system as the FHIR registry: the value set resolves by its url once the
        ;; module is required (`$expand #:url`, a binding's value set)
        (register-resources! (list valueset) #:source (variable-reference->module-source (#%variable-reference)))
        (provide source expression compose valueset)
        (module+ main
          (write-fhir-json valueset #:indent 2) (newline)))]))
