//! Read recent valid records without decoding the entire append-only log.
use std::io::{self, Read, Seek, SeekFrom};

pub(super) fn read_recent<R: Read + Seek, T>(
    reader: &mut R,
    limit: usize,
    mut decode: impl FnMut(&str, u64) -> Option<T>,
) -> io::Result<Vec<T>> {
    let mut values = Vec::new();
    if limit == 0 {
        return Ok(values);
    }
    // Fix the endpoint so concurrent appends do not extend this read indefinitely.
    let mut position = reader.seek(SeekFrom::End(0))?;
    let mut chunk = [0u8; 8192];
    let mut reversed_line = Vec::new();
    while position > 0 {
        let count = position.min(chunk.len() as u64) as usize;
        position -= count as u64;
        reader.seek(SeekFrom::Start(position))?;
        reader.read_exact(&mut chunk[..count])?;
        for index in (0..count).rev() {
            if chunk[index] == b'\n' {
                if let Some(value) =
                    decode_line(&mut reversed_line, position + index as u64 + 1, &mut decode)?
                {
                    values.push(value);
                    if values.len() == limit {
                        return Ok(values);
                    }
                }
            } else {
                reversed_line.push(chunk[index]);
            }
        }
    }
    if let Some(value) = decode_line(&mut reversed_line, 0, &mut decode)? {
        values.push(value);
    }
    Ok(values)
}

fn decode_line<T>(
    reversed: &mut Vec<u8>,
    offset: u64,
    decode: &mut impl FnMut(&str, u64) -> Option<T>,
) -> io::Result<Option<T>> {
    reversed.reverse();
    let line = std::str::from_utf8(reversed)
        .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))?;
    let value = if line.trim().is_empty() {
        None
    } else {
        decode(line, offset)
    };
    reversed.clear();
    Ok(value)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    fn numbers(input: &str, limit: usize) -> Vec<u32> {
        read_recent(&mut Cursor::new(input.as_bytes()), limit, |line, _| {
            line.trim().parse().ok()
        })
        .unwrap()
    }

    #[test]
    fn newest_valid_records_with_or_without_final_newline() {
        for input in ["1\n2\n3", "1\n2\n3\n", "1\r\n2\r\n3\r\n"] {
            assert_eq!(numbers(input, 2), vec![3, 2]);
        }
    }

    #[test]
    fn malformed_and_blank_records_do_not_consume_limit() {
        assert_eq!(numbers("1\n2\ninvalid\n \n3\nbroken", 3), vec![3, 2, 1]);
    }

    #[test]
    fn empty_zero_and_unlimited_reads() {
        assert!(numbers("", 3).is_empty());
        assert!(numbers("1\n2", 0).is_empty());
        assert_eq!(numbers("1\n2", usize::MAX), vec![2, 1]);
        assert_eq!(numbers("1", 5), vec![1]);
    }

    #[test]
    fn long_unicode_record_crosses_chunk_boundaries() {
        let long = "á🦀".repeat(9000);
        let input = format!("old\n{long}\nnew\n");
        let values = read_recent(&mut Cursor::new(input.as_bytes()), 2, |line, _| {
            Some(line.to_owned())
        })
        .unwrap();
        assert_eq!(values, vec!["new".to_owned(), long]);
    }

    #[test]
    fn small_limit_does_not_read_historical_prefix() {
        struct Counted {
            inner: Cursor<Vec<u8>>,
            bytes: usize,
        }
        impl Read for Counted {
            fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
                let count = self.inner.read(buf)?;
                self.bytes += count;
                Ok(count)
            }
        }
        impl Seek for Counted {
            fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
                self.inner.seek(position)
            }
        }
        let mut reader = Counted {
            inner: Cursor::new(format!("{}2\n3\n", "1\n".repeat(500_000)).into_bytes()),
            bytes: 0,
        };
        let values = read_recent(&mut reader, 2, |line, _| line.parse::<u32>().ok()).unwrap();
        assert_eq!(values, vec![3, 2]);
        assert_eq!(reader.bytes, 8192);
    }

    #[test]
    fn reports_byte_offsets() {
        let values = read_recent(&mut Cursor::new(b"one\ntwo\nthree"), 5, |_, offset| {
            Some(offset)
        })
        .unwrap();
        assert_eq!(values, vec![8, 4, 0]);
    }
}
