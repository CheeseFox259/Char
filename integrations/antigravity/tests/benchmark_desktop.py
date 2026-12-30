import json

from benchmark import measure
from test_desktop_integration import DesktopIntegrationTest


if __name__ == '__main__':
    case = DesktopIntegrationTest()
    try:
        case.setUp()
        result = measure(case)
    finally:
        case.doCleanups()
    print(json.dumps(result, indent=2))
