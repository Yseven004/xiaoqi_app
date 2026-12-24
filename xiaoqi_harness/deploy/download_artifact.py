#!/usr/bin/env python3
"""Download a GitHub Actions artifact in verified, resumable ranges."""
import concurrent.futures
import hashlib
import http.client
import os
import pathlib
import shutil
import sys
import threading
import time
import urllib.error
import urllib.request

TOKEN = os.environ.get("GITHUB_TOKEN", "")
API_URL = os.environ["XIAOQI_ARTIFACT_API"]
EXPECTED = os.environ["XIAOQI_ARTIFACT_SHA256"].lower().removeprefix("sha256:")
TOTAL = int(os.environ["XIAOQI_ARTIFACT_SIZE"])
OUT = pathlib.Path(os.environ["XIAOQI_ARTIFACT_OUTPUT"])
PARTS = OUT.parent / (OUT.name + ".parts")
CHUNK = 4 * 1024 * 1024
WORKERS = int(os.environ.get("XIAOQI_ARTIFACT_WORKERS", "48"))


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def signed_url() -> str:
    req = urllib.request.Request(
        API_URL,
        headers={
            "Authorization": "Bearer " + TOKEN,
            "Accept": "application/vnd.github+json",
            "User-Agent": "xiaoqi-local-download",
            "X-GitHub-Api-Version": "2022-11-28",
        },
    )
    opener = urllib.request.build_opener(
        NoRedirect, urllib.request.ProxyHandler({})
    )
    try:
        with opener.open(req, timeout=60):
            raise RuntimeError("artifact API returned no redirect")
    except urllib.error.HTTPError as error:
        if error.code in (301, 302, 303, 307, 308):
            location = error.headers.get("Location")
            if not location:
                raise RuntimeError("artifact redirect has no location")
            return location
        if error.code == 401:
            raise RuntimeError("GitHub authentication failed")
        raise


def fetch_range(url: str, start: int, end: int) -> bytes:
    req = urllib.request.Request(
        url,
        headers={
            "Range": f"bytes={start}-{end}",
            "User-Agent": "xiaoqi-local-download",
        },
    )
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open(req, timeout=180) as response:
        if response.status != 206:
            raise RuntimeError(f"range request returned HTTP {response.status}")
        data = response.read()
    if len(data) != end - start + 1:
        raise RuntimeError("range response was incomplete")
    return data


def download_part(index: int) -> pathlib.Path:
    start = index * CHUNK
    end = min(TOTAL, start + CHUNK) - 1
    expected = end - start + 1
    part = PARTS / f"{index:05d}.part"
    if part.exists() and part.stat().st_size == expected:
        return part
    last_error: Exception | None = None
    for attempt in range(6):
        try:
            url = signed_url()
            data = fetch_range(url, start, end)
            temporary = part.with_suffix(".tmp")
            with temporary.open("wb") as stream:
                stream.write(data)
            os.replace(temporary, part)
            return part
        except (OSError, RuntimeError, http.client.HTTPException) as error:
            last_error = error
            time.sleep(min(20, 2**attempt))
    raise RuntimeError(f"part {index} failed: {last_error}")


def main() -> None:
    if not TOKEN:
        raise SystemExit("GITHUB_TOKEN is required")
    PARTS.mkdir(parents=True, exist_ok=True)
    count = (TOTAL + CHUNK - 1) // CHUNK
    existing = sum(
        1
        for index in range(count)
        if (PARTS / f"{index:05d}.part").is_file()
        and (PARTS / f"{index:05d}.part").stat().st_size
        == min(TOTAL, (index + 1) * CHUNK) - index * CHUNK
    )
    print(f"parts={count} existing={existing} workers={WORKERS}", flush=True)
    completed = 0
    lock = threading.Lock()
    started = time.monotonic()

    def worker(index: int) -> None:
        nonlocal completed
        download_part(index)
        with lock:
            completed += 1
            if completed % 20 == 0 or completed == count:
                elapsed = time.monotonic() - started
                print(
                    f"progress {completed}/{count} "
                    f"{completed * CHUNK / 1048576:.0f}MiB {elapsed:.0f}s",
                    flush=True,
                )

    with concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS) as pool:
        futures = [pool.submit(worker, index) for index in range(count)]
        for future in concurrent.futures.as_completed(futures):
            future.result()

    digest = hashlib.sha256()
    with OUT.open("wb") as output:
        for index in range(count):
            with (PARTS / f"{index:05d}.part").open("rb") as part:
                while True:
                    block = part.read(4 * 1024 * 1024)
                    if not block:
                        break
                    digest.update(block)
                    output.write(block)
    if OUT.stat().st_size != TOTAL:
        raise SystemExit("downloaded artifact has the wrong size")
    actual = digest.hexdigest()
    if actual != EXPECTED:
        raise SystemExit("downloaded artifact SHA-256 mismatch")
    print(f"ARTIFACT_DOWNLOAD_VERIFIED size={TOTAL} sha256={actual}", flush=True)
    shutil.rmtree(PARTS, ignore_errors=True)


if __name__ == "__main__":
    main()
