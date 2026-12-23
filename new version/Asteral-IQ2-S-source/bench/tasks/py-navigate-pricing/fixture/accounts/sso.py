"""Accounts: sso."""
from dataclasses import dataclass
from typing import Dict, List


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

def create_invite(item_id: str, name: str = "") -> Invite:
    """Create a invite."""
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
class Role:
    id: str
    name: str
    active: bool = True

_ROLES: Dict[str, Role] = {}


def restore_role(item_id: str, name: str = "") -> Role:
    """Restore a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def transfer_role(item_id: str, name: str = "") -> Role:
    """Transfer a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def list_role(item_id: str, name: str = "") -> Role:
    """List a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def validate_role(item_id: str, name: str = "") -> Role:
    """Validate a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def all_roles() -> List[Role]:
    return sorted(_ROLES.values(), key=lambda i: i.name)


@dataclass
class User:
    id: str
    name: str
    active: bool = True

_USERS: Dict[str, User] = {}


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

def archive_user(item_id: str, name: str = "") -> User:
    """Archive a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def restore_user(item_id: str, name: str = "") -> User:
    """Restore a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def all_users() -> List[User]:
    return sorted(_USERS.values(), key=lambda i: i.name)

