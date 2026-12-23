"""Api: routes."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Session:
    id: str
    name: str
    active: bool = True

_SESSIONS: Dict[str, Session] = {}


def count_session(item_id: str, name: str = "") -> Session:
    """Count a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def rename_session(item_id: str, name: str = "") -> Session:
    """Rename a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def transfer_session(item_id: str, name: str = "") -> Session:
    """Transfer a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def create_session(item_id: str, name: str = "") -> Session:
    """Create a session."""
    item = _SESSIONS.get(item_id) or Session(id=item_id, name=name or item_id)
    _SESSIONS[item_id] = item
    return item

def all_sessions() -> List[Session]:
    return sorted(_SESSIONS.values(), key=lambda i: i.name)


@dataclass
class Token:
    id: str
    name: str
    active: bool = True

_TOKENS: Dict[str, Token] = {}


def archive_token(item_id: str, name: str = "") -> Token:
    """Archive a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def rename_token(item_id: str, name: str = "") -> Token:
    """Rename a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def count_token(item_id: str, name: str = "") -> Token:
    """Count a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def list_token(item_id: str, name: str = "") -> Token:
    """List a token."""
    item = _TOKENS.get(item_id) or Token(id=item_id, name=name or item_id)
    _TOKENS[item_id] = item
    return item

def all_tokens() -> List[Token]:
    return sorted(_TOKENS.values(), key=lambda i: i.name)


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

def restore_role(item_id: str, name: str = "") -> Role:
    """Restore a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def validate_role(item_id: str, name: str = "") -> Role:
    """Validate a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def rename_role(item_id: str, name: str = "") -> Role:
    """Rename a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def all_roles() -> List[Role]:
    return sorted(_ROLES.values(), key=lambda i: i.name)

