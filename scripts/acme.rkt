#!/usr/bin/env racket
#lang racket
; Copyright (C) 2026  wormt <209373679+wormt@users.noreply.github.com>
; SPDX-License-Identifier: AGPL-3.0-or-later
;
; This program is free software: you can redistribute it and/or modify
; it under the terms of the GNU Affero General Public License as published by
; the Free Software Foundation, either version 3 of the License, or
; (at your option) any later version.
;
; This program is distributed in the hope that it will be useful,
; but WITHOUT ANY WARRANTY; without even the implied warranty of
; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
; GNU Affero General Public License for more details.
;
; You should have received a copy of the GNU Affero General Public License
; along with this program.  If not, see <https://www.gnu.org/licenses/>.

(require ffi/unsafe
  racket/file
  racket/system)

(define domains '("brainworm.homes" "awk.brainworm.homes"))

(unless (zero? ((get-ffi-obj "geteuid" (ffi-lib #f) (_fun -> _int))))
  (error 'acme "Must run as root."))

(define umask! (get-ffi-obj "umask" (ffi-lib #f) (_fun _uint -> _uint)))
(umask! #o077)

(unless (directory-exists? "/etc/nginx/certs/")
  (make-directory* "/etc/nginx/certs/")
  (file-or-directory-permissions "/etc/nginx/certs/" #o700))

(unless (file-exists? "/etc/nginx/certs/account.key")
  (unless (zero? (system*/exit-code
                   (find-executable-path "openssl")
                   "genrsa"
                   "-out"
                   "/etc/nginx/certs/account.key"
                   "4096"))
    (error 'acme "account key generation failed")))

(define (ensure-cert domain)
  (define key-path (format "/etc/nginx/certs/~a.key" domain))
  (define csr-path (format "/etc/nginx/certs/~a.csr" domain))
  (define crt-path (format "/etc/nginx/certs/~a.crt" domain))
  (define tmp-path (format "/etc/nginx/certs/~a.crt.tmp" domain))

  (umask! #o077)
  (unless (file-exists? key-path)
    (unless (zero? (system*/exit-code
                     (find-executable-path "openssl")
                     "genrsa"
                     "-out"
                     key-path
                     "4096"))
      (error 'acme (format "domain key generation failed for ~a" domain))))

  (unless (file-exists? csr-path)
    (unless (zero? (system*/exit-code
                     (find-executable-path "openssl")
                     "req"
                     "-new"
                     "-key"
                     key-path
                     "-subj"
                     (format "/CN=~a" domain)
                     "-out"
                     csr-path))
      (error 'acme (format "CSR generation failed for ~a" domain))))

  (cond
    [(and (file-exists? crt-path)
          (zero?
           (parameterize ([current-output-port (open-output-nowhere)]
                          [current-error-port (open-output-nowhere)])
             (system*/exit-code
              (find-executable-path "openssl")
              "x509"
              "-in"
              crt-path
              "-noout"
              "-checkend"
              (number->string (* 30 86400))))))
     #f]
    [else
     (when (file-exists? tmp-path)
       (delete-file tmp-path))
     (umask! #o022)
     (call-with-output-file
      tmp-path
      (lambda (output)
        (parameterize ([current-output-port output])
          (unless (zero? (system*/exit-code
                           (find-executable-path "acme_tiny")
                           "--account-key"
                           "/etc/nginx/certs/account.key"
                           "--csr"
                           csr-path
                           "--acme-dir"
                           "/var/www/challenges/"))
            (error 'acme (format "certificate issuance failed for ~a" domain)))))
      #:exists 'error
      #:permissions #o600)
     (rename-file-or-directory tmp-path crt-path #t)
     (file-or-directory-permissions crt-path #o644)
     #t]))

(define renewed? #f)
(define failed? #f)

(for ([domain (in-list domains)])
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (eprintf "acme: ~a\n" (exn-message e))
                     (set! failed? #t))])
    (when (ensure-cert domain)
      (set! renewed? #t))))

(when renewed?
  (unless (zero? (system*/exit-code
                  (find-executable-path "nginx")
                  "-c"
                  "/etc/nginx/nginx.conf"
                  "-s"
                  "reload"))
    (error 'acme "nginx reload failed")))

(when failed?
  (exit 1))
