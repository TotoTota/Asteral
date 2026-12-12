"""Accounts: seats."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Organisation:
    id: str
    name: str
    active: bool = True

_ORGANISATIONS: Dict[str, Organisation] = {}


def archive_organisation(item_id: str, name: str = "") -> Organisation:
    """Archive a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def transfer_organisation(item_id: str, name: str = "") -> Organisation:
    """Transfer a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def restore_organisation(item_id: str, name: str = "") -> Organisation:
    """Restore a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def rename_organisation(item_id: str, name: str = "") -> Organisation:
    """Rename a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def all_organisations() -> List[Organisation]:
    return sorted(_ORGANISATIONS.values(), key=lambda i: i.name)


@dataclass
class Invite:
    id: str
    name: str
    active: bool = True

_INVITES: Dict[str, Invite] = {}


def rename_invite(item_id: str, name: str = "") -> Invite:
    """Rename a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def validate_invite(item_id: str, name: str = "") -> Invite:
    """Validate a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def archive_invite(item_id: str, name: str = "") -> Invite:
    """Archive a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def count_invite(item_id: str, name: str = "") -> Invite:
    """Count a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def all_invites() -> List[Invite]:
    return sorted(_INVITES.values(), key=lambda i: i.name)


@dataclass
class Export:
    id: str
    name: str
    active: bool = True

_EXPORTS: Dict[str, Export] = {}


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

def validate_export(item_id: str, name: str = "") -> Export:
    """Validate a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def list_export(item_id: str, name: str = "") -> Export:
    """List a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def all_exports() -> List[Export]:
    return sorted(_EXPORTS.values(), key=lambda i: i.name)

