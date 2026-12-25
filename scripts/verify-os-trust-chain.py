#!/usr/bin/env python3
"""Verify Secure Boot and dm-verity release artifacts without mounting the WIC."""
import argparse
import base64
import hashlib
import json
import re
import ssl
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from uuid import UUID


PKCS7_GUID = UUID("4aafd29d-68df-49ee-8aa9-347d375665a7").bytes_le
X509_GUID = UUID("a5c059a1-94e4-4aa7-87b5-ab155c2bf072").bytes_le


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args):
    subprocess.run(args, check=True)


def enrolled_certificates(data, name):
    """Read X.509 entries in the variable data after EFI_VARIABLE_AUTHENTICATION_2."""
    efi_time_size = 16
    win_certificate_guid_size = 24
    auth_header_size = efi_time_size + win_certificate_guid_size
    require(len(data) > auth_header_size, f"{name}: truncated EFI authentication header")
    length, revision, kind, cert_type = struct.unpack_from("<IHH16s", data, efi_time_size)
    offset = efi_time_size + length
    require(length > win_certificate_guid_size and offset < len(data) and
            (revision, kind, cert_type) == (0x0200, 0x0EF1, PKCS7_GUID),
            f"{name}: invalid EFI authentication header")

    certificates = []
    esl_header_size = 28
    owner_guid_size = 16
    while offset < len(data):
        require(len(data) - offset >= esl_header_size, f"{name}: truncated EFI signature list")
        sig_type, list_size, header_size, sig_size = struct.unpack_from("<16sIII", data, offset)
        entries_start = offset + esl_header_size + header_size
        list_end = offset + list_size
        require(entries_start < list_end <= len(data) and sig_size > owner_guid_size and
                (list_end - entries_start) % sig_size == 0,
                f"{name}: invalid EFI signature list sizes")
        if sig_type == X509_GUID:
            require(header_size == 0, f"{name}: unexpected X.509 signature list header")
            for entry in range(entries_start, list_end, sig_size):
                certificates.append(data[entry + owner_guid_size:entry + sig_size])
        offset = list_end
    return certificates


def require_partition_contents(wic, partition, sector_size, artifact):
    require(0 < artifact.stat().st_size <= partition["size"] * sector_size,
            f"{artifact.name} does not fit WIC partition {partition['name']}")
    with artifact.open("rb") as source, wic.open("rb") as image:
        image.seek(partition["start"] * sector_size)
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            require(image.read(len(chunk)) == chunk,
                    f"{artifact.name} differs from WIC partition {partition['name']}")


def cmdline_tokens(raw):
    raw = raw.rstrip(b"\0")
    require(b"\0" not in raw, "embedded NUL in signed .cmdline")
    return raw.decode().split()


def verify_pcr_sections(uki, scratch, expected_public):
    public = scratch / "pcr-public.pem"
    signatures = scratch / "pcr-signature.json"
    public.unlink(missing_ok=True)
    signatures.unlink(missing_ok=True)
    run("objcopy", "--dump-section", f".pcrpkey={public}",
        "--dump-section", f".pcrsig={signatures}", uki, scratch / "objcopy.efi")
    require(public.is_file() and signatures.is_file(), f"{uki.name}: missing PCR sections")
    require(public.read_bytes().rstrip(b"\0") == expected_public,
            f"{uki.name}: embedded PCR public key differs from the staged key")
    # systemd hashes i2d_PublicKey(), the PKCS#1 RSAPublicKey DER for RSA.
    key_der = subprocess.check_output(
        ("openssl", "rsa", "-pubin", "-in", public, "-RSAPublicKey_out", "-outform", "DER"),
        stderr=subprocess.DEVNULL,
    )
    fingerprint = hashlib.sha256(key_der).hexdigest()
    banks = json.loads(signatures.read_bytes().rstrip(b"\0"))
    require(isinstance(banks, dict) and isinstance(banks.get("sha256"), list),
            f"{uki.name}: missing SHA-256 PCR signature bank")
    entries = banks["sha256"]
    require(any(isinstance(entry, dict) and entry.get("pkfp") == fingerprint for entry in entries),
            f"{uki.name}: PCR signature public key fingerprint mismatch")
    require(any(isinstance(entry, dict) and entry.get("pcrs") == [11] and
                entry.get("pkfp") == fingerprint and
                not entry.get("phase") and isinstance(entry.get("pol"), str) and
                re.fullmatch(r"[a-f0-9]{64}", entry["pol"]) and
                isinstance(entry.get("sig"), str) and
                base64.b64decode(entry["sig"], validate=True)
                for entry in entries), f"{uki.name}: missing signed PCR 11 policy")


def verify_no_pcr_sections(uki, scratch):
    for section, filename in ((".pcrsig", "rescue-pcr-signature.json"),
                              (".pcrpkey", "rescue-pcr-public.pem")):
        out = scratch / filename
        out.unlink(missing_ok=True)
        try:
            run("objcopy", "--dump-section", f"{section}={out}", uki, scratch / "objcopy.efi")
        except subprocess.CalledProcessError:
            pass
        require(not out.exists() or out.stat().st_size == 0,
                f"{uki.name}: rescue UKI must not embed {section} PCR auto-unlock policy")


def verify(wic, deploy, version, tpm=False):
    run("sfdisk", "--verify", wic)
    table = json.loads(subprocess.check_output(("sfdisk", "--json", wic)))["partitiontable"]
    parts = table["partitions"]
    require(table["label"] == "gpt" and len(parts) == 6, "expected a six-partition GPT")
    esp_type = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
    root_type = "4f68bce3-e8cd-4db1-96e7-fbcaf984b709"
    verity_type = "2c7357ed-ebd2-46d9-aec1-23d437ec2bf5"
    data_type = "0fc63daf-8483-4772-8e79-3d69d8477de4"
    require([part["type"].lower() for part in parts] ==
            [esp_type, root_type, verity_type, root_type, verity_type, data_type],
            "unexpected GPT partition types or order")
    require([part["uuid"].lower() for part in parts] ==
            [f"dedec1a0-0000-4000-8000-00000000000{suffix}" for suffix in "eacbdf"],
            "unexpected GPT partition UUIDs or order")
    prefix = f"duduclaw-os_{version}"
    require([part["name"] for part in parts] ==
            ["ESP", prefix, f"duduclaw-verity_{version}", "_empty", "_empty", "duduclaw-data"],
            "unexpected GPT partition labels or order")
    # sfdisk reports type-specific bits as GUID:60,63 (ReadOnly, NoAuto),
    # optionally preceded by named attributes such as RequiredPartition.
    for index, required in ((3, {"60", "63"}), (4, {"60", "63"}), (5, {"59"})):
        attrs = parts[index].get("attrs", "")
        bits = re.search(r"(?:^|\s)GUID:(\d+(?:,\d+)*)(?:\s|$)", attrs)
        require(bits and required <= set(bits[1].split(",")),
                f"GPT partition {index + 1} lacks required attributes "
                f"GUID:{','.join(sorted(required))} (attrs={attrs!r})")
    sector_size = table["sectorsize"]
    if tpm:
        with wic.open("rb") as image:
            image.seek(parts[5]["start"] * sector_size + 1024)
            superblock = image.read(1024)
        require(superblock[0x38:0x3A] == b"\x53\xef" and
                superblock[0x78:0x88].rstrip(b"\0") == b"duduclaw-new",
                "TPM factory /data lacks the ext4 factory marker")
    esp = f"{wic}@@{parts[0]['start'] * sector_size}"
    keys = deploy / "duduclaw-sb-keys"
    root_hash = (deploy / f"{prefix}.verity-x86-64.roothash").read_text().strip()
    require(re.fullmatch(r"[a-f0-9]{64}", root_hash), "invalid SHA-256 roothash")

    # Ensure WIC preserved the ext4 bytes that veritysetup hashed and the
    # hash tree that will also be used for OTA updates.
    require_partition_contents(wic, parts[1], sector_size, deploy / f"{prefix}.root-a-content.ext4")
    require_partition_contents(wic, parts[2], sector_size, deploy / f"{prefix}.verity-x86-64.raw")

    with tempfile.TemporaryDirectory(prefix="release-os-esp-", dir=deploy) as tmp:
        scratch = Path(tmp)

        def extract(name, destination):
            run("mcopy", "-i", esp, f"::/{name}", destination)
            require(destination.stat().st_size > 0, f"ESP file is empty: {name}")
            return destination

        cert = keys / "db.crt"
        cert_der = ssl.PEM_cert_to_DER_cert(cert.read_text().strip())
        for name in ("PK.auth", "KEK.auth", "db.auth"):
            auth = extract(f"loader/keys/auto/{name}", scratch / name).read_bytes()
            require(auth == (keys / name).read_bytes(), f"ESP {name} differs from deploy")
            certificates = enrolled_certificates(auth, name)
            require(certificates, f"{name}: no enrolled X.509 certificate")
            if name == "db.auth":
                require(cert_der in certificates, "db.crt is absent from the X.509 entries in db.auth")
        loader = extract("loader/loader.conf", scratch / "loader.conf")
        require(re.search(r"^secure-boot-enroll[ \t]+force[ \t]*$", loader.read_text(), re.M),
                "ESP loader.conf does not enable factory auto-enrollment")

        boot = extract("EFI/BOOT/BOOTX64.EFI", scratch / "BOOTX64.EFI")
        run("sbverify", "--cert", cert, boot)
        slot_a = extract(f"EFI/Linux/{prefix}.efi", scratch / "slot-a.efi")
        rescue = extract("EFI/Linux/duduclaw-os-rescue.efi", scratch / "rescue.efi")
        slot_b = deploy / f"{prefix}.slot-b.efi"
        if tpm:
            pcr_public = (keys / "pcr-public.pem").read_bytes()
            require(re.fullmatch(rb"-----BEGIN PUBLIC KEY-----\n[A-Za-z0-9+/=\n]+-----END PUBLIC KEY-----\n",
                                 pcr_public), "invalid staged PCR public key PEM")
        for uki, index, is_rescue in ((slot_a, 1, False), (rescue, 1, True), (slot_b, 3, False)):
            run("sbverify", "--cert", cert, uki)
            if tpm:
                if is_rescue:
                    verify_no_pcr_sections(uki, scratch)
                else:
                    verify_pcr_sections(uki, scratch, pcr_public)
            cmdline = scratch / f"{uki.stem}.cmdline"
            # Give objcopy a separate output so the verified PE stays untouched.
            run("objcopy", "--dump-section", f".cmdline={cmdline}", uki, scratch / "objcopy.efi")
            tokens = cmdline_tokens(cmdline.read_bytes())
            for key, value in (("root", f"PARTUUID={parts[index]['uuid']}"),
                               ("hashdev", f"PARTUUID={parts[index + 1]['uuid']}"),
                               ("roothash", root_hash)):
                actual = [token.split("=", 1)[1] for token in tokens if token.startswith(f"{key}=")]
                require([token.lower() for token in actual] == [value.lower()],
                        f"{uki.name}: incorrect or duplicate {key} in signed .cmdline")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("wic", type=Path)
    parser.add_argument("deploy", type=Path)
    parser.add_argument("version")
    parser.add_argument("--tpm", action="store_true")
    args = parser.parse_args()
    try:
        verify(args.wic, args.deploy, args.version, args.tpm)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"Error: trust chain verification failed: {error}")
    print("Trust chain verification PASS: GPT, ESP enrollment, PE signatures and verity artifacts.")
