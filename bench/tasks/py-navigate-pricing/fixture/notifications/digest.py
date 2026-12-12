"""Notifications: digest."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Export:
    id: str
    name: str
    active: bool = True

_EXPORTS: Dict[str, Export] = {}


def count_export(item_id: str, name: str = "") -> Export:
    """Count a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def list_export(item_id: str, name: str = "") -> Export:
    """List a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def archive_export(item_id: str, name: str = "") -> Export:
    """Archive a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def create_export(item_id: str, name: str = "") -> Export:
    """Create a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def all_exports() -> List[Export]:
    return sorted(_EXPORTS.values(), key=lambda i: i.name)


@dataclass
class Domain:
    id: str
    name: str
    active: bool = True

_DOMAINS: Dict[str, Domain] = {}


def transfer_domain(item_id: str, name: str = "") -> Domain:
    """Transfer a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def archive_domain(item_id: str, name: str = "") -> Domain:
    """Archive a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def rename_domain(item_id: str, name: str = "") -> Domain:
    """Rename a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def validate_domain(item_id: str, name: str = "") -> Domain:
    """Validate a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def all_domains() -> List[Domain]:
    return sorted(_DOMAINS.values(), key=lambda i: i.name)


@dataclass
class Session:
    id: str
    name: str
    active: bool = True

_SESSIONS: Dict[str, Session] = {}


def rename_session(item_id: str, name: str = "") -> Session:
    """Rename a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def restore_session(item_id: str, name: str = "") -> Session:
    """Restore a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def create_session(item_id: str, name: str = "") -> Session:
    """Create a session."""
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

