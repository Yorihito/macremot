// swift-tools-version: 5.10
import PackageDescription
let package = Package(name:"RemoteCore", platforms:[.macOS(.v14),.iOS(.v17)], products:[.library(name:"RemoteCore",targets:["RemoteCore"])],targets:[.target(name:"RemoteCore",path:"Core"),.testTarget(name:"RemoteTests",dependencies:["RemoteCore"],path:"Tests")])
