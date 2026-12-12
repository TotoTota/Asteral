"""Api: pagination."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Export:
    id: str
    name: str
    active: bool = True

_EXPORTS: Dict[str, Export] = {}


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

def rename_export(item_id: str, name: str = "") -> Export:
    """Rename a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def count_export(item_id: str, name: str = "") -> Export:
    """Count a export."""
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


def rename_organisation(item_id: str, name: str = "") -> Organisation:
    """Rename a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def archive_organisation(item_id: str, name: str = "") -> Organisation:
    """Archive a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def validate_organisation(item_id: str, name: str = "") -> Organisation:
    """Validate a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def create_organisation(item_id: str, name: str = "") -> Organisation:
    """Create a organisation."""
    item = _ORGANISATIONS.get(item_id) or Organisation(id=item_id, name=name or item_id)
    _ORGANISATIONS[item_id] = item
    return item

def all_organisations() -> List[Organisation]:
    return sorted(_ORGANISATIONS.values(), key=lambda i: i.name)


@dataclass
class User:
    id: str
    name: str
    active: bool = True

_USERS: Dict[str, User] = {}


def rename_user(item_id: str, name: str = "") -> User:
    """Rename a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def count_user(item_id: str, name: str = "") -> User:
    """Count a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def transfer_user(item_id: str, name: str = "") -> User:
    """Transfer a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def validate_user(item_id: str, name: str = "") -> User:
    """Validate a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def all_users() -> List[User]:
    return sorted(_USERS.values(), key=lambda i: i.name)

