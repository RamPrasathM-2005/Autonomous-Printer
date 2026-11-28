"""Printer targets permit LAN devices without permitting arbitrary service probes."""
import ipaddress
import re
from urllib.parse import urlsplit


def validate_queue(value):
    if not isinstance(value, str) or not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]{0,126}', value):
        raise ValueError('Invalid CUPS queue name.')
    return value


def validate_address(value):
    address = ipaddress.ip_address(value)
    if address.is_loopback or address.is_link_local or address.is_multicast or address.is_unspecified or address.is_reserved:
        raise ValueError('Printer address is not an allowed network target.')
    if not address.is_private:
        raise ValueError('Printer must use a private LAN address.')
    return str(address)


def validate_uri(value):
    if not value:
        return None
    if len(value) > 1024 or any(ord(c) < 32 or c.isspace() for c in value):
        raise ValueError('Invalid printer URI.')
    uri = urlsplit(value)
    if uri.scheme in ('usb', 'dnssd'):
        if not uri.netloc or uri.username or uri.password or uri.fragment:
            raise ValueError('Invalid local printer URI.')
        return None
    ports = {'socket': {9100}, 'ipp': {631}, 'ipps': {631, 443}, 'lpd': {515}}
    if uri.scheme not in ports or not uri.hostname or uri.username or uri.password or uri.fragment or uri.query:
        raise ValueError('Unsupported printer URI.')
    port = uri.port or {'socket': 9100, 'ipp': 631, 'ipps': 631, 'lpd': 515}[uri.scheme]
    if port not in ports[uri.scheme]:
        raise ValueError('Unsupported printer port.')
    try:
        ipaddress.ip_address(uri.hostname)
    except ValueError:
        if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.-]{0,252}', uri.hostname) or uri.hostname.lower() == 'localhost':
            raise ValueError('Invalid printer hostname.')
    else:
        validate_address(uri.hostname)
    return uri.hostname, port


def resolve_target(host, port):
    import socket
    addresses = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    if not addresses:
        raise ValueError('Printer hostname could not be resolved.')
    for result in addresses:
        validate_address(result[4][0])
    return addresses[0]
