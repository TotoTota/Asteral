"""Accounts: invites."""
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

def archive_session(item_id: str, name: str = "") -> Session:
    """Archive a session."""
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
class User:
    id: str
    name: str
    active: bool = True

_USERS: Dict[str, User] = {}


def transfer_user(item_id: str, name: str = "") -> User:
    """Transfer a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def restore_user(item_id: str, name: str = "") -> User:
    """Restore a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def create_user(item_id: str, name: str = "") -> User:
    """Create a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def list_user(item_id: str, name: str = "") -> User:
    """List a user."""
    item = _USERS.get(item_id) or User(id=item_id, name=name or item_id)
    _USERS[item_id] = item
    return item

def all_users() -> List[User]:
    return sorted(_USERS.values(), key=lambda i: i.name)


@dataclass
class Webhook:
    id: str
    name: str
    active: bool = True

_WEBHOOKS: Dict[str, Webhook] = {}


def list_webhook(item_id: str, name: str = "") -> Webhook:
    """List a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def archive_webhook(item_id: str, name: str = "") -> Webhook:
    """Archive a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def transfer_webhook(item_id: str, name: str = "") -> Webhook:
    """Transfer a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def count_webhook(item_id: str, name: str = "") -> Webhook:
    """Count a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def all_webhooks() -> List[Webhook]:
    return sorted(_WEBHOOKS.values(), key=lambda i: i.name)

