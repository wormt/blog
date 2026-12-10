#!/usr/bin/env python3
# Copyright (C) 2026  wormt <209373679+wormt@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

from __future__ import annotations

import os
import subprocess  # ruff: ignore[suspicious-subprocess-import]
import sys
from dataclasses import dataclass
from email.parser import BytesParser
from email.policy import default as email_policy

WASMTIME = '@wasmtime@'
AWK_CWASM = '@awk_cwasm@'

TIMEOUT_MS = 500
MAX_MEM = 32 * 1024 * 1024
MAX_PROG = 120 * 1024
MAX_OUT = 1024 * 1024


@dataclass(frozen=True, slots=True)
class HttpError:
    status: str
    message: str


@dataclass(frozen=True, slots=True)
class AwkRequest:
    program: str
    stdin: bytes


@dataclass(frozen=True, slots=True)
class AwkResult:
    stdout: bytes
    stderr: bytes
    exit_code: int
    timed_out: bool


def reply(status: str, body: bytes, exit_code: int | None = None) -> None:
    out = sys.stdout.buffer
    out.write(f'Status: {status}\r\n'.encode('ascii'))
    out.write(b'Content-Type: text/plain; charset=utf-8\r\n')
    if exit_code is not None:
        out.write(f'X-Awk-Exit-Code: {exit_code}\r\n'.encode('ascii'))
    out.write(b'\r\n')
    out.write(body)
    out.flush()


def run_awk(req: AwkRequest) -> AwkResult:
    cmd = [
        WASMTIME,
        'run',
        '-C',
        'cache=n',
        '--allow-precompiled',
        '-W',
        f'timeout={TIMEOUT_MS}ms',
        '-W',
        f'max-memory-size={MAX_MEM}',
        '--argv0',
        'awk',
        AWK_CWASM,
        '-safe',
        '--',
        req.program,
    ]
    try:
        proc = subprocess.run(  # ruff: ignore[subprocess-without-shell-equals-true]
            cmd,
            input=req.stdin,
            capture_output=True,
            timeout=(TIMEOUT_MS / 1000.0) + 0.5,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return AwkResult(stdout=b'', stderr=b'', exit_code=124, timed_out=True)

    if proc.returncode != 0 and b'wasm trap:' in proc.stderr:
        if b'wasm trap: interrupt' in proc.stderr:
            return AwkResult(
                stdout=proc.stdout[:MAX_OUT],
                stderr=b'',
                exit_code=124,
                timed_out=True,
            )
        return AwkResult(
            stdout=proc.stdout[:MAX_OUT],
            stderr=b'awk trapped\n',
            exit_code=1,
            timed_out=False,
        )
    return AwkResult(
        stdout=proc.stdout[:MAX_OUT],
        stderr=proc.stderr[:MAX_OUT],
        exit_code=proc.returncode,
        timed_out=False,
    )


def parse_request() -> AwkRequest | HttpError:
    ct = os.environ.get('CONTENT_TYPE', '')
    if not ct.lower().startswith('multipart/form-data'):
        return HttpError(
            '415 Unsupported Media Type',
            'Content-Type must be multipart/form-data',
        )

    header = f'Content-Type: {ct}\r\nMIME-Version: 1.0\r\n\r\n'
    msg = BytesParser(policy=email_policy).parsebytes(
        header.encode('latin-1') + sys.stdin.buffer.read()
    )
    if not msg.is_multipart():
        return HttpError('400 Bad Request', 'invalid multipart body')

    program: str | None = None
    stdin_bytes = b''
    for part in msg.iter_parts():
        name = part.get_param('name', header='content-disposition')
        raw = part.get_payload(decode=True)
        if not isinstance(raw, bytes):
            continue
        if name == 'program':
            program = raw.decode('utf-8', errors='replace')
        elif name == 'input':
            stdin_bytes = raw

    if not program:
        return HttpError('400 Bad Request', 'program field is required')
    if len(program.encode('utf-8')) > MAX_PROG:
        return HttpError('413 Payload Too Large', 'program too large')
    return AwkRequest(program=program, stdin=stdin_bytes)


def main() -> None:
    if os.environ.get('REQUEST_METHOD', '').upper() != 'POST':
        reply('405 Method Not Allowed', b'POST required\n')
        return

    req = parse_request()
    if isinstance(req, HttpError):
        reply(req.status, (req.message + '\n').encode('utf-8'))
        return

    res = run_awk(req)
    body = res.stdout if res.stdout or res.exit_code == 0 else res.stderr
    reply(
        '408 Request Timeout' if res.timed_out else '200 OK',
        body,
        res.exit_code,
    )


if __name__ == '__main__':
    main()
