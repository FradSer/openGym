"""Validate the hard-locked QA runner ready path and locate the separate App by metadata."""
import re
import plistlib
from pathlib import Path

QA_DEVICE = 'E8F02659-5D5C-4193-8864-71AF6612DA71'
APPLICATION_ROOT = Path('/Users/FradSer/Library/Developer/CoreSimulator/Devices') / QA_DEVICE / 'data/Containers/Data/Application'
UUID_PATTERN = re.compile(r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}')


def qa_runner_container_from_ready(ready_path: Path, token: str | None = None) -> Path:
    """Validate runner/continuation ancestry only; this is never the training-data App."""
    assert ready_path.is_absolute(), 'QA ready path must be absolute'
    assert '..' not in ready_path.parts, 'QA ready path must not traverse parents'
    assert ready_path.resolve(strict=False) == ready_path, 'QA ready path must be canonical and contain no symlinks'
    try:
        parts = ready_path.relative_to(APPLICATION_ROOT).parts
    except ValueError as exc:
        raise AssertionError('Ready path must belong to the exact independent QA device') from exc
    assert len(parts) == 4, 'Unexpected QA ready path depth'
    app_uuid, temporary, gate_folder, filename = parts
    assert UUID_PATTERN.fullmatch(app_uuid), 'App container must have a UUID name'
    assert temporary == 'tmp' and filename == 'ready.json'
    prefix = 'opengym-full-flow-'
    assert gate_folder.startswith(prefix)
    folder_token = gate_folder[len(prefix):]
    assert UUID_PATTERN.fullmatch(folder_token), 'Gate folder must have a UUID token'
    if token is not None:
        assert isinstance(token, str) and UUID_PATTERN.fullmatch(token)
        assert folder_token == token, 'Ready JSON token must match its folder exactly'
    container = APPLICATION_ROOT / app_uuid
    assert ready_path.parents[2] == container
    return container


def find_qa_app_container() -> Path:
    """Find exactly one canonical QA App container by its authoritative bundle metadata."""
    assert APPLICATION_ROOT.is_absolute() and APPLICATION_ROOT.resolve(strict=False) == APPLICATION_ROOT, 'QA application root must be canonical'
    assert APPLICATION_ROOT.is_dir(), 'QA application root is unavailable'
    matches: list[Path] = []
    for container in APPLICATION_ROOT.iterdir():
        if not UUID_PATTERN.fullmatch(container.name):
            continue
        assert not container.is_symlink() and container.resolve(strict=False) == container, 'Simulator App container must not be a symlink'
        if not container.is_dir():
            continue
        metadata = container / '.com.apple.mobile_container_manager.metadata.plist'
        if not metadata.exists():
            continue
        assert metadata.is_file() and not metadata.is_symlink() and metadata.resolve(strict=False) == metadata, 'Container metadata must be a canonical regular file'
        try:
            identity = plistlib.loads(metadata.read_bytes())
        except (OSError, plistlib.InvalidFileException, ValueError, TypeError) as exc:
            raise AssertionError('Unable to validate simulator container metadata') from exc
        assert isinstance(identity, dict), 'Container metadata must be a dictionary'
        if identity.get('MCMMetadataIdentifier') == 'ch.opengym.native':
            matches.append(container)
    assert len(matches) == 1, 'Expected exactly one metadata-identified QA App container'
    container = matches[0]
    training = container / 'Library/Application Support/OpenGymNative/training.json'
    assert training.is_file() and not training.is_symlink() and training.resolve(strict=False) == training, 'QA training file must exist as a canonical regular file'
    return container
