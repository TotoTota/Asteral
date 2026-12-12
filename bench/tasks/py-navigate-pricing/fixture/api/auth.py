"""Api: auth."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Session:
    id: str
    name: str
    active: bool = True

_SESSIONS: Dict[str, Session] = {}


def archive_session(item_id: str, name: str = "") -> Session:
    """Archive a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def restore_session(item_id: str, name: str = "") -> Session:
    """Restore a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def validate_session(item_id: str, name: str = "") -> Session:
    """Validate a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def transfer_session(item_id: str, name: str = "") -> Session:
    """Transfer a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def all_sessions() -> List[Session]:
    return sorted(_SESSIONS.values(), key=lambda i: i.name)


@dataclass
class Export:
    id: str
    name: str
    active: bool = True

_EXPORTS: Dict[str, Export] = {}


def list_export(item_id: str, name: str = "") -> Export:
    """List a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def rename_export(item_id: str, name: str = "") -> Export:
    """Rename a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def transfer_export(item_id: str, name: str = "") -> Export:
    """Transfer a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def validate_export(item_id: str, name: str = "") -> Export:
    """Validate a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def all_exports() -> List[Export]:
    return sorted(_EXPORTS.values(), key=lambda i: i.name)


@dataclass
class Organisation:
    id: str
    name: str
    active: bool = True

_ORGANISATIONS: Dict[str, Organisation] = {}


def create_organisation(item_id: str, name: str = "") -> Organisation:
    """Create a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def restore_organisation(item_id: str, name: str = "") -> Organisation:
    """Restore a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def list_organisation(item_id: str, name: str = "") -> Organisation:
    """List a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def validate_organisation(item_id: str, name: str = "") -> Organisation:
    """Validate a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def all_organisations() -> List[Organisation]:
    return sorted(_ORGANISATIONS.values(), key=lambda i: i.name)

