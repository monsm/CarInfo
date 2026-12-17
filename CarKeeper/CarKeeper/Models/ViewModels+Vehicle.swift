import Foundation

// MARK: - VM: vehicle / user profile domain
// Split out of ViewModels.swift (round 2) - see that file's header note.

extension VM {

    static func carSel(
        _ cars: [[String: Any]],
        _ carId: String
    ) -> (options: [(id: String, name: String)], index: Int,
          car: [String: Any]?, count: Int) {
        let options = cars.map { c in
            let typed = CACar(FlexObject(c))
            let cname = typed?.carName ?? ""
            let plate = typed?.plateNumber ?? ""
            let name = "\(cname) \(plate)".trimmingCharacters(in: .whitespaces)
            let id = typed?.carId ?? ""
            return (id, name)
        }
        var idx = options.firstIndex { $0.0 == carId } ?? 0
        if idx < 0 { idx = 0 }
        return (options, idx, idx < cars.count ? cars[idx] : nil, cars.count)
    }

    static func maintenancePlan(_ carRaw: [String: Any]?, _ control: [String: Any]?) -> MaintenancePlan? {
        let typedControl = CAControlStatus(FlexObject(control))
        let typedCar = CACar(FlexObject(carRaw))
        guard let cur = typedControl?.totalOdometer, cur > 0 else { return nil }
        let srvLast = typedCar?.lastMaintainMileage.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        let srvInterval = typedCar?.maintainSpaceMileage.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        let localLast = UserDefaults.standard.integer(forKey: MaintenanceConstants.lastServiceMileageKey)
        guard let last = srvLast ?? (localLast > 0 ? localLast : nil) else { return nil }
        guard let interval = srvInterval else {
            return nil
        }
        return MaintenancePlan(current: Int(cur.rounded()),
                               last: last,
                               interval: interval,
                               fromServer: srvLast != nil)
    }

    static func vehicleSummary(_ carRaw: [String: Any]?, _ control: [String: Any]? = nil) -> VehicleSummary? {
        guard carRaw != nil else { return nil }
        let c = CACar(FlexObject(carRaw))
        let pinCN: [String: String] = ["exist": "已设置", "none": "未设置"]
        let pinKey = (c?.pin ?? "").lowercased()
        let insuranceEnd = VM.antiSentinel(c?.insuranceEndDate) ?? ""
        let serviceEnd = VM.antiSentinel(c?.tserviceEndtime) ?? ""
        let vname = c?.carName ?? ""
        let vplate = c?.plateNumber ?? ""
        let vvin = c?.vin ?? ""
        let vcolor = c?.color ?? ""
        let parts = [c?.modelCode ?? "", c?.confName ?? ""].filter { !$0.isEmpty }
        let vmodel = parts.isEmpty ? "--" : parts.joined(separator: " · ")
        let plan = maintenancePlan(carRaw, control)
        let mileageNow = plan?.current
        var serviceReminder: String? = nil
        if let plan {
            if plan.remaining <= 0 {
                serviceReminder = "已到保养里程！超出计划 \(abs(plan.remaining)) km"
            } else if plan.remaining < 5000 {
                serviceReminder = "下次保养：再跑 \(plan.remaining) km"
            }
        }

        return VehicleSummary(
            name: vname,
            plate: vplate.isEmpty ? "未上牌" : vplate,
            vin: vvin,
            isNev: (c?.isNev ?? 0) == 1,
            pinText: pinCN[pinKey] ?? (c?.pin ?? "--"),
            pinCls: pinKey == "exist" ? "ok" : "warn",
            model: vmodel,
            color: vcolor.isEmpty ? "--" : vcolor,
            insuranceEnd: insuranceEnd,
            insuranceDays: VM.daysUntil(insuranceEnd),
            serviceEnd: serviceEnd,
            serviceDays: VM.daysUntil(serviceEnd),
            serviceReminder: serviceReminder,
            mileage: mileageNow
        )
    }

    static func userModel(_ uRaw: [String: Any]?) -> UserVM? {
        guard uRaw != nil else { return nil }
        let u = CAUserInfo(FlexObject(uRaw))
        let name = (u?.userFullname ?? u?.userNickname) ?? ""
        let nameFinal = name.isEmpty ? "车主" : name
        let mobile = u?.mobile ?? ""
        let mobileText: String = {
            guard !mobile.isEmpty else { return "--" }
            guard mobile.count >= 11 else { return mobile }
            return String(mobile.prefix(3)) + "****" + String(mobile.suffix(4))
        }()
        let authed = u?.realnameAuthed ?? false
        let nickname = u?.userNickname ?? ""
        let genderRaw = u?.gender ?? ""
        let genderCN: [String: String] = ["m": "男", "f": "女"]
        let gender = genderCN[genderRaw] ?? genderRaw
        let lastLogin = u?.lastLoginTime ?? ""
        let lastLoginClean = lastLogin.hasSuffix(".0") ? String(lastLogin.dropLast(2)) : lastLogin
        let source = u?.source ?? ""
        return UserVM(
            name: nameFinal,
            avatar: (u?.userNickname ?? nameFinal).prefix(1).uppercased() as String,
            mobile: mobileText,
            authed: authed,
            nickname: nickname.isEmpty ? "未设置昵称" : nickname,
            gender: gender.isEmpty ? "" : gender,
            birthday: u?.birthday ?? "",
            lastLoginTime: (lastLoginClean.count > 10 ? String(lastLoginClean.suffix(10)) : lastLoginClean),
            source: source
        )
    }
}
