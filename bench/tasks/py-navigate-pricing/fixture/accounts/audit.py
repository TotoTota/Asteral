"""Accounts: audit."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Export:
    id: str
    name: str
    active: bool = True

_EXPORTS: Dict[str, Export] = {}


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

def list_export(item_id: str, name: str = "") -> Export:
    """List a export."""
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

def archive_domain(item_id: str, name: str = "") -> Domain:
    """Archive a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def count_domain(item_id: str, name: str = "") -> Domain:
    """Count a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def all_domains() -> List[Domain]:
    return sorted(_DOMAINS.values(), key=lambda i: i.name)


@dataclass
class Role:
    id: str
    name: str
    active: bool = True

_ROLES: Dict[str, Role] = {}


def transfer_role(item_id: str, name: str = "") -> Role:
    """Transfer a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def archive_role(item_id: str, name: str = "") -> Role:
    """Archive a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def list_role(item_id: str, name: str = "") -> Role:
    """List a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def restore_role(item_id: str, name: str = "") -> Role:
    """Restore a role."""
    item = _ROLES.get(item_id) or Role(id=item_id, name=name or item_id)
    _ROLES[item_id] = item
    return item

def all_roles() -> List[Role]:
    return sorted(_ROLES.values(), key=lambda i: i.name)

