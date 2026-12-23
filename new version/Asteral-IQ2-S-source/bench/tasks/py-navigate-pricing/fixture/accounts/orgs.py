"""Accounts: orgs."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Role:
    id: str
    name: str
    active: bool = True

_ROLES: Dict[str, Role] = {}


def create_role(item_id: str, name: str = "") -> Role:
    """Create a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def transfer_role(item_id: str, name: str = "") -> Role:
    """Transfer a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def validate_role(item_id: str, name: str = "") -> Role:
    """Validate a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def count_role(item_id: str, name: str = "") -> Role:
    """Count a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def all_roles() -> List[Role]:
    return sorted(_ROLES.values(), key=lambda i: i.name)


@dataclass
class Seat:
    id: str
    name: str
    active: bool = True

_SEATS: Dict[str, Seat] = {}


def list_seat(item_id: str, name: str = "") -> Seat:
    """List a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def validate_seat(item_id: str, name: str = "") -> Seat:
    """Validate a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def create_seat(item_id: str, name: str = "") -> Seat:
    """Create a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def count_seat(item_id: str, name: str = "") -> Seat:
    """Count a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def all_seats() -> List[Seat]:
    return sorted(_SEATS.values(), key=lambda i: i.name)


@dataclass
class Token:
    id: str
    name: str
    active: bool = True

_TOKENS: Dict[str, Token] = {}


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

def count_token(item_id: str, name: str = "") -> Token:
    """Count a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def transfer_token(item_id: str, name: str = "") -> Token:
    """Transfer a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def all_tokens() -> List[Token]:
    return sorted(_TOKENS.values(), key=lambda i: i.name)

