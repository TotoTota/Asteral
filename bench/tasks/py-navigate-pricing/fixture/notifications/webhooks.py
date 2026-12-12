"""Notifications: webhooks."""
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

def restore_session(item_id: str, name: str = "") -> Session:
    """Restore a session."""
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
class Seat:
    id: str
    name: str
    active: bool = True

_SEATS: Dict[str, Seat] = {}


def archive_seat(item_id: str, name: str = "") -> Seat:
    """Archive a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def restore_seat(item_id: str, name: str = "") -> Seat:
    """Restore a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def count_seat(item_id: str, name: str = "") -> Seat:
    """Count a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def validate_seat(item_id: str, name: str = "") -> Seat:
    """Validate a seat."""
    item = _SEATS.get(item_id) or Seat(id=item_id, name=name or item_id)
    _SEATS[item_id] = item
    return item

def all_seats() -> List[Seat]:
    return sorted(_SEATS.values(), key=lambda i: i.name)


@dataclass
class Invite:
    id: str
    name: str
    active: bool = True

_INVITES: Dict[str, Invite] = {}


def validate_invite(item_id: str, name: str = "") -> Invite:
    """Validate a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def rename_invite(item_id: str, name: str = "") -> Invite:
    """Rename a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def restore_invite(item_id: str, name: str = "") -> Invite:
    """Restore a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def transfer_invite(item_id: str, name: str = "") -> Invite:
    """Transfer a invite."""
    item = _INVITES.get(item_id) or Invite(id=item_id, name=name or item_id)
    _INVITES[item_id] = item
    return item

def all_invites() -> List[Invite]:
    return sorted(_INVITES.values(), key=lambda i: i.name)

