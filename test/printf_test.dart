import 'package:flutter_test/flutter_test.dart';
import 'package:logdict_viewer/parser/printf.dart';

void main() {
  test('%u', () {
    expect(renderLog('Connected (err %u)', [0]), 'Connected (err 0)');
    expect(
      renderLog('Unexpected KeySafe state struct version %u', [0]),
      'Unexpected KeySafe state struct version 0',
    );
  });

  test('%llu (length modifiers stripped)', () {
    expect(renderLog('Timestamp: %llu', [45]), 'Timestamp: 45');
  });

  test('mixed %s and %u', () {
    expect(
      renderLog(
        '%s: Received message protocol %u with %u bytes',
        ['comProcessRxMessages', 220, 18],
      ),
      'comProcessRxMessages: Received message protocol 220 with 18 bytes',
    );
  });

  test('%s(%u)%s', () {
    expect(
      renderLog('Ends at %s(%u)%s', ['01.01.1970 00:00:00Z', 0, '']),
      'Ends at 01.01.1970 00:00:00Z(0)',
    );
  });

  test('%d signed negative', () {
    expect(
      renderLog('Failed to update advertising data (err %d)', [-22]),
      'Failed to update advertising data (err -22)',
    );
  });

  test('%x and %X', () {
    expect(renderLog('%x', [0xDEAD]), 'dead');
    expect(renderLog('%X', [0xDEAD]), 'DEAD');
    expect(renderLog('%#x', [0xDEAD]), '0xdead');
    expect(renderLog('%08x', [0xDEAD]), '0000dead');
  });

  test('%c char', () {
    expect(renderLog('%c', [0x41]), 'A');
  });

  test('%p pointer', () {
    expect(renderLog('addr=%p', [0x1234]), 'addr=0x1234');
  });

  test('%f float', () {
    expect(renderLog('%.2f', [3.14159]), '3.14');
  });

  test('width / precision / flags', () {
    expect(renderLog('|%5d|', [42]), '|   42|');
    expect(renderLog('|%-5d|', [42]), '|42   |');
    expect(renderLog('|%05d|', [42]), '|00042|');
    expect(renderLog('|%+d|', [42]), '|+42|');
    expect(renderLog('|%.4d|', [42]), '|0042|');
  });

  test('%% literal', () {
    expect(renderLog('100%% done', []), '100% done');
  });
}
