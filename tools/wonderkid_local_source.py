"""Read bounded, explicitly named members from a user's CPKs. Never writes game data."""
from pathlib import Path
import re
import struct
from vendor.cpk import cpkread

MAX_MEMBER = 128 * 1024 * 1024
MAX_TOTAL = 256 * 1024 * 1024
MAX_TABLE = 32 * 1024 * 1024

def require(condition, message):
    if not condition:
        raise ValueError(message)

def direct_file(root, relative):
    root = Path(root).resolve(strict=True)
    require(isinstance(relative, str) and re.fullmatch(r'[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*', relative)
            and '..' not in relative.split('/'), 'Invalid local source path')
    filename = root.joinpath(*relative.split('/'))
    resolved = filename.resolve(strict=True)
    require(resolved.is_relative_to(root) and filename == resolved and resolved.is_file(), 'Source path is not a direct file')
    cursor = filename
    while cursor != root:
        require(not cursor.is_symlink(), 'Source links are not allowed')
        cursor = cursor.parent
    return resolved

def bounded_table(stream, length, offset, magic, max_rows):
    require(isinstance(offset,int) and 0<=offset<=length-48,'CPK table offset exceeds archive')
    stream.seek(offset);header=stream.read(16)
    require(header[:4]==magic,'Unexpected CPK table header')
    size=struct.unpack_from('<Q',header,8)[0]+8
    require(32<=size<=MAX_TABLE and offset+16+size<=length,'CPK table exceeds bound')
    # Inspect row count before utf_parse allocates its list/dictionaries.
    prefix=stream.read(32);require(prefix[:4]==b'@UTF','Unexpected UTF table header')
    inner=struct.unpack_from('>I',prefix,4)[0]
    rows,strings,data,_,columns,row_size,count=struct.unpack_from('>IIIIHHI',prefix,8)
    require(inner+8<=size and inner>=24 and 0<count<=max_rows and 0<columns<=64
            and count*columns<=2000000 and rows>=24 and rows+row_size*count<=inner
            and 24<=strings<=inner and 24<=data<=inner,'UTF table exceeds structural bounds')
    rest=stream.read(size-32);require(len(rest)==size-32,'Truncated UTF table')
    return cpkread.utf_parse(prefix+rest)

def bounded_toc(stream,length):
    header=bounded_table(stream,length,0,b'CPK ',1)[0]
    offset,content=header['TocOffset'],header.get('ContentOffset',0)
    require(isinstance(content,int) and 0<=content<=length,'CPK content offset exceeds archive')
    return (min(offset,content) if content else offset),bounded_table(stream,length,offset,b'TOC ',200000)

def read_members(game, records):
    require(isinstance(records, list) and 0 < len(records) <= 256, 'Invalid source member count')
    archives = {};expectations={};total=0
    for row in records:
        archive, member = row['archive'], row['member']
        require(re.fullmatch(r'Data/dt(?:11_x64|16_all|20_eng_x64|20_tur_x64)\.cpk', archive), 'Unapproved source archive')
        require(isinstance(member,str) and 0 < len(member) < 240 and '\\' not in member
                and '..' not in member.split('/') and not member.startswith('/'), 'Invalid source member')
        archives.setdefault(archive, []).append(member)
        expectations[(archive,member)]=row.get('source')
    found = {}
    for archive, wanted_list in archives.items():
        wanted = set(wanted_list)
        require(len(wanted) == len(wanted_list), 'Duplicate source request')
        filename = direct_file(game, archive)
        with filename.open('rb') as stream:
            length = filename.stat().st_size
            base, rows = bounded_toc(stream,length)
            for row in rows:
                member = cpkread.path_of(row).replace('\\', '/')
                if member not in wanted:
                    continue
                key = (archive, member)
                require(key not in found, 'Duplicate CPK member')
                offset, size = base + row['FileOffset'], row['FileSize']
                require(isinstance(offset,int) and isinstance(size,int) and 0 <= offset < length
                        and 0 < size <= MAX_MEMBER and offset + size <= length, 'CPK member exceeds bounds')
                stream.seek(offset); data = stream.read(size)
                require(len(data) == size, 'Truncated CPK member')
                if data.startswith(b'CRILAYLA'):
                    require(len(data) >= 272 and struct.unpack_from('<I',data,8)[0] + 256 <= MAX_MEMBER
                            and struct.unpack_from('<I',data,12)[0]+272==len(data),
                            'CPK expanded member exceeds limit')
                    require(total+struct.unpack_from('<I',data,8)[0]+256<=MAX_TOTAL,'CPK total exceeds bound')
                    data = cpkread.crilayla(data)
                require(0 < len(data) <= MAX_MEMBER, 'Source member exceeds limit')
                total+=len(data);require(total<=MAX_TOTAL,'CPK total exceeds bound')
                expected=expectations[key]
                if expected:require(len(data)==expected['bytes'],'CPK source size changed')
                found[key] = data
        require(all((archive,member) in found for member in wanted), 'Required CPK member is missing')
    return found
