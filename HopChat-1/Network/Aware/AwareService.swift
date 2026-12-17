//
//  AwareService.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 11/12/2026.
//

import WiFiAware

let awareServiceName = "_hoppin-poc._udp"


@available(iOS 26, *)
extension WAPublishableService {
    static var pocService: WAPublishableService {
        allServices[awareServiceName]!
    }
}


@available(iOS 26, *)
extension WASubscribableService {
    static var pocService: WASubscribableService {
        allServices[awareServiceName]!
    }
}
