"""Accounts: users."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Token:
    id: str
    name: str
    active: bool = True

_TOKENS: Dict[str, Token] = {}


def rename_token(item_id: str, name: str = "") -> Token:
    """Rename a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def validate_token(item_id: str, name: str = "") -> Token:
    """Validate a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def restore_token(item_id: str, name: str = "") -> Token:
    """Restore a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def create_token(item_id: str, name: str = "") -> Token:
    """Create a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def all_tokens() -> List[Token]:
    return sorted(_TOKENS.values(), key=lambda i: i.name)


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

def transfer_user(item_id: str, name: str = "") -> User:
    """Transfer a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def list_user(item_id: str, name: str = "") -> User:
    """List a user."""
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


@dataclass
class Invite:
    id: str
    name: str
    active: bool = True

_INVITES: Dict[str, Invite] = {}


def create_invite(item_id: str, name: str = "") -> Invite:
    """Create a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def validate_invite(item_id: str, name: str = "") -> Invite:
    """Validate a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def count_invite(item_id: str, name: str = "") -> Invite:
    """Count a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def restore_invite(item_id: str, name: str = "") -> Invite:
    """Restore a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def all_invites() -> List[Invite]:
    return sorted(_INVITES.values(), key=lambda i: i.name)

