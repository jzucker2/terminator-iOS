import CoreData
import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Each schema version's shape, as Core Data hashes it, recorded when the version first shipped.
/// A version that has been on any phone, a test build included, must never change: a store saved
/// with its old shape would then match no version, and the app couldn't open it (the roadmap's
/// "Schema versions that can't go wrong", AGENTS.md's "SwiftData schema"). A change to a stored
/// property needs a new version instead.
///
/// Adding a version: add it to ``recorded`` with the hashes this test prints for it. Never edit
/// a version's hashes to make the test pass.
@Suite("Schema versions never change") struct SchemaFreezeTests {
    static let recorded: [String: [String: String]] = [
        "SchemaV1": [
            "CachedActivity": "9Nd8PoouuMM+++wq9rwXpOSSBn8zy+gCJvo2BBndPW0=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "SNVZJGCWevTD/wyZfSgZNe/jJyx5aogPXSLWI6BjnsA=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV2": [
            "CachedActivity": "IEvPPBcXoxgCbfRkp8bck0zKMW85KXKBIXwNSspNZB4=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "SNVZJGCWevTD/wyZfSgZNe/jJyx5aogPXSLWI6BjnsA=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV3": [
            "CachedActivity": "IEvPPBcXoxgCbfRkp8bck0zKMW85KXKBIXwNSspNZB4=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "CebnLMVlGOarAVCc6fZqquMjdUs4MxYDnCidKdA05Io=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV4": [
            "CachedActivity": "y8y2KCHFUoq10Khs5ymvxNAqMk/pC37lJdTO3aE9UMc=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "CebnLMVlGOarAVCc6fZqquMjdUs4MxYDnCidKdA05Io=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV5": [
            "CachedActivity": "y8y2KCHFUoq10Khs5ymvxNAqMk/pC37lJdTO3aE9UMc=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "CebnLMVlGOarAVCc6fZqquMjdUs4MxYDnCidKdA05Io=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV6": [
            "CachedActivity": "y8y2KCHFUoq10Khs5ymvxNAqMk/pC37lJdTO3aE9UMc=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "CebnLMVlGOarAVCc6fZqquMjdUs4MxYDnCidKdA05Io=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV7": [
            "CachedActivity": "y8y2KCHFUoq10Khs5ymvxNAqMk/pC37lJdTO3aE9UMc=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "CebnLMVlGOarAVCc6fZqquMjdUs4MxYDnCidKdA05Io=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "fdgZ0hQ87pAm8nuZjiFSMb1yy+CIdchsQNMKkwGJ2YE=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV8": [
            "CachedActivity": "y8y2KCHFUoq10Khs5ymvxNAqMk/pC37lJdTO3aE9UMc=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "CebnLMVlGOarAVCc6fZqquMjdUs4MxYDnCidKdA05Io=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV9": [
            "CachedActivity": "y8y2KCHFUoq10Khs5ymvxNAqMk/pC37lJdTO3aE9UMc=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "pgK7KxGjjUrCNgDBD+MTtQPNNHHXhogNjsNTN6aG8uc=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV10": [
            "CachedActivity": "38JULkQvHHtJn8r35VuAkFnjJEA5gOfTZChNX8DQ/io=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "Affrc7Uvrml10Ni3PI6YJNxJcqiYmqObrhjzd46Sg40=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV11": [
            "CachedActivity": "xHAZL+7vrwsuk+smIcTQ1xVdnpUXJp3u22qB0oFOT+g=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "20nMvSkmUeB3/c4TE+7wyUlUOUvizFneAgmXQ4QNgMg=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV12": [
            "CachedActivity": "xHAZL+7vrwsuk+smIcTQ1xVdnpUXJp3u22qB0oFOT+g=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "WP4gmzzQqYT/V5sSPN2eHCH75Cc/BfALsJOeC0wgEFc=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV13": [
            "CachedActivity": "xHAZL+7vrwsuk+smIcTQ1xVdnpUXJp3u22qB0oFOT+g=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "WP4gmzzQqYT/V5sSPN2eHCH75Cc/BfALsJOeC0wgEFc=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV14": [
            "CachedActivity": "uzVcdEbF4Ea0bN48gMl08qTfAGwyKmzU2744ajc3AT0=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV15": [
            "CachedActivity": "Dd2UJgXV54RDtULPgXxrCu6VYMSo2dfoTp2gUBiosbw=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV16": [
            "CachedActivity": "v1DdMlAmZA5P35oT/qms7/xdnHYoF+0NUcInwqov/Lw=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV17": [
            "CachedActivity": "v1DdMlAmZA5P35oT/qms7/xdnHYoF+0NUcInwqov/Lw=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedNamePresets": "8svJyK6e32cBsjdtMsJWChOsI3jn/4KSfrYdrkTk+Ys=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV18": [
            "CachedActivity": "v1DdMlAmZA5P35oT/qms7/xdnHYoF+0NUcInwqov/Lw=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedExercise": "NwlmQfqrWjvuMOd0CeoXunjqfJVApFF9AhWf5XM5sdc=",
            "CachedExerciseLibrary": "BxwavtxTcnQ4uIizeXVJ45VmLqwF/1qz8JK4+dJzqNM=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedNamePresets": "8svJyK6e32cBsjdtMsJWChOsI3jn/4KSfrYdrkTk+Ys=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV19": [
            "CachedActivity": "v1DdMlAmZA5P35oT/qms7/xdnHYoF+0NUcInwqov/Lw=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedExercise": "NwlmQfqrWjvuMOd0CeoXunjqfJVApFF9AhWf5XM5sdc=",
            "CachedExerciseLibrary": "BxwavtxTcnQ4uIizeXVJ45VmLqwF/1qz8JK4+dJzqNM=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedNamePresets": "8svJyK6e32cBsjdtMsJWChOsI3jn/4KSfrYdrkTk+Ys=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "CachedWorkout": "xjQQM+FG9MOHLul+K0HrZk5OylVvJ1PpTedPu1maMB8=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ],
        "SchemaV20": [
            "CachedActivity": "v1DdMlAmZA5P35oT/qms7/xdnHYoF+0NUcInwqov/Lw=",
            "CachedCheckIn": "9UUNuRc2SJPq7Eq4AuPypz5TY81UmAub8KNZUQq8v34=",
            "CachedDay": "zsS3TwFH2qDMFfzg1kBSQ3/l2vapHE/t48E+tuyVaVo=",
            "CachedExercise": "NwlmQfqrWjvuMOd0CeoXunjqfJVApFF9AhWf5XM5sdc=",
            "CachedExerciseLibrary": "BxwavtxTcnQ4uIizeXVJ45VmLqwF/1qz8JK4+dJzqNM=",
            "CachedGear": "kedXaX7nsykhbqBaKhY/WWa2aQ1z3Uc/ttVlSk5WQFA=",
            "CachedHome": "ny2qUtHkxVnqdXrrLmjRa1OnfI39WL2PH/rioopPmUc=",
            "CachedInjury": "+mvnom+QOBqPgPpM3ud4XW2tmrNOyKGLZj1hPvh8lac=",
            "CachedMeasurement": "bOx8SwgemarPpgGS67hUtnX/7Knujt+75Qc9/FLO+7I=",
            "CachedNamePresets": "8svJyK6e32cBsjdtMsJWChOsI3jn/4KSfrYdrkTk+Ys=",
            "CachedProfile": "8BM8kB3vytuHYhEIWgdHfOD/EFcV/8/FceJ71fid7ZU=",
            "CachedRecords": "BIS8xBxPJ+Fd8A++QokS4eu72QjCH2s9nhFkfn19kac=",
            "CachedRotation": "psPYJ/HjafFM2D/cdQmSxQTfpsUKwdavksyU4wZj62k=",
            "CachedRoutine": "idHzTkXA0b6loxcInA7m8Sn6NOqfsvYLX6AMYXuk6LU=",
            "CachedWorkout": "xjQQM+FG9MOHLul+K0HrZk5OylVvJ1PpTedPu1maMB8=",
            "PendingOperation": "TzpE7KbcK11sy8Bg5iOh5ogep/s0mYH/dVtDbLhsJBA=",
            "SyncIssue": "IRdliQ9vPXDoL6ShTveuZIfTWtO0+QeVv04c/yVTOMg="
        ]
    ]

    /// Each entity's version hash, base64, by name: what a store's metadata is matched against.
    static func hashes(of version: any VersionedSchema.Type) -> [String: String] {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: version.models) else { return [:] }
        return model.entityVersionHashesByName.mapValues { $0.base64EncodedString() }
    }

    static func name(of version: any VersionedSchema.Type) -> String {
        String(describing: version)
    }

    /// The hashes as code to paste into ``recorded``.
    static func code(for versions: [any VersionedSchema.Type]) -> String {
        versions.map { version in
            let entities = hashes(of: version).sorted { $0.key < $1.key }
                .map { "            \"\($0.key)\": \"\($0.value)\"" }
                .joined(separator: ",\n")
            return "        \"\(name(of: version))\": [\n\(entities)\n        ]"
        }.joined(separator: ",\n")
    }

    @Test func everyVersionIsRecorded() {
        let versions = TerminatorMigrationPlan.schemas
        let missing = versions.filter { Self.recorded[Self.name(of: $0)] == nil }
        #expect(missing.isEmpty, "Record these versions' hashes in SchemaFreezeTests.recorded:\n\(Self.code(for: missing))")
        #expect(Set(Self.recorded.keys) == Set(versions.map(Self.name)), "A recorded version isn't in the migration plan")
    }

    @Test(arguments: TerminatorMigrationPlan.schemas.map(SchemaFreezeTests.name))
    func aVersionKeepsItsShape(_ name: String) throws {
        let version = try #require(TerminatorMigrationPlan.schemas.first { Self.name(of: $0) == name })
        let recorded = try #require(Self.recorded[name], "\(name) isn't recorded yet")
        #expect(
            Self.hashes(of: version) == recorded,
            """
            \(name) changed shape. A version that has shipped can't change: add a new version with the change instead \
            (AGENTS.md, "SwiftData schema"). Its hashes now:
            \(Self.code(for: [version]))
            """
        )
    }
}
