//
//  AwareService.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 11/12/2026.
//

import WiFiAware

/// Must match the key under `WiFiAwareServices` in Info.plist, or the lookups
/// below crash. Two phones only find each other if both use the same name.
let awareServiceName = "_hoppin._tcp"


@available(iOS 26, *)
extension WAPublishableService {
    static var hoppin: WAPublishableService {
        allServices[awareServiceName]!
    }
}


@available(iOS 26, *)
extension WASubscribableService {
    static var hoppin: WASubscribableService {
        allServices[awareServiceName]!
    }
}
